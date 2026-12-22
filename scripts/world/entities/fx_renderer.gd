extends RefCounted
## Stateless surface and overlay rendering helpers for ProjectileFX.

const NAVAL_FX := preload("res://art/naval_fx.png")
const TRACERS := [Color("ffce66"), Color("ff863c"), Color("71e6ff")]
const FALLOUT_SECONDS := 12
const BLAST_RADIUS := 210.0

const SKY := [Color.TRANSPARENT, Color("ff792732"), Color("09174478"), Color("28415c45"), Color("c8e6fa29"), Color("ce904449"), Color("c5d6dc58")]

static func draw_weather(layer: Node2D, kind: int, time: float) -> void:
	if kind == 0: return
	var size := layer.get_viewport_rect().size
	layer.draw_set_transform_matrix(layer.get_global_transform_with_canvas().affine_inverse())
	layer.draw_rect(Rect2(Vector2.ZERO, size), SKY[kind])
	if kind == 6:
		for i in 12:
			var center := (Vector2(377 * i + time * 13, 173 * i + sin(time * 0.17 + i) * 25)).posmodv(size)
			layer.draw_texture_rect_region(NAVAL_FX, Rect2(center - Vector2(420, 140), Vector2(840, 280)), Rect2(640,800,160,160), Color("e5f2f827"))
		return
	if kind < 3: return
	var wind: Vector2 = [Vector2(-170, 640), Vector2(24, 55), Vector2(320, 21)][kind - 3]
	for i in 240:
		var depth := 0.55 + (i % 13) * 0.065
		var p := (Vector2(137 * i, 307 * i) + wind * (time * depth)).posmodv(size)
		match kind:
			3: layer.draw_line(p, p + wind * (0.022 * depth), Color("b0dcff65"), depth)
			4: layer.draw_circle(p + Vector2(sin(time + i) * 9, 0), depth * 1.7, Color("f6fbffbc"))
			5: layer.draw_line(p, p + wind * 0.14, Color("ffe0a31c"), depth * 3)

static func draw_frame(layer: Node2D, pos: Vector2, width: float, frame: int, alpha: float) -> void:
	var size := Vector2(width, width / RTSCamera.DEPTH)
	var source := Rect2(Vector2(frame % 8, frame / 8) * 160.0, Vector2(160, 160))
	layer.draw_texture_rect_region(NAVAL_FX, Rect2(pos - size * Vector2(0.5, 0.65), size), source, Color(1, 1, 1, alpha))

static func draw_ordnance(layer: Node2D, pos: Vector2, angle: float, width: float, bomb: bool) -> void:
	layer.draw_set_transform_matrix(RTSCamera.sprite_transform(pos, (Vector2.from_angle(angle) * Vector2(1, RTSCamera.DEPTH)).angle()))
	if not bomb:
		var nozzle := Vector2.LEFT * width * 0.31
		var plume := Vector2.LEFT * width * (0.50 + 0.09 * sin(pos.x + pos.y))
		layer.draw_line(nozzle, nozzle + plume, Color("ff782799"), width * 0.18)
		layer.draw_line(nozzle, nozzle + plume * 0.65, Color("fff4af"), width * 0.075)
	var source := Rect2(1120 if bomb else 0, 800, 160, 160)
	layer.draw_texture_rect_region(NAVAL_FX, Rect2(-Vector2.ONE * width * 0.5, Vector2.ONE * width), source)
	layer.draw_set_transform(Vector2.ZERO)

static func draw_fallen_tree(layer: Node2D, wreck: Dictionary) -> void:
	var t := smoothstep(0.0, 0.65, 9.0 - wreck.life)
	var tip: Vector2 = wreck.pos + Vector2.UP.lerp(Vector2.from_angle(wreck.branch), t) * 28
	var fade := minf(1, wreck.life)
	layer.draw_line(wreck.pos, tip, Color("402e23", fade), 5)
	for i in 5:
		var p := tip + Vector2.from_angle(i * 2.4) * 6
		layer.draw_circle(p, 6, Color(Color("576a36").lerp(Color("342923"), t), fade))
	if wreck.life > 5: draw_frame(layer, tip, 26, 25 + int(wreck.life * 13) % 9, minf(1, wreck.life - 5))

static func draw_ruins(layer: Node2D, wreck: Dictionary) -> void:
	var age: float = 12.0 - wreck.life
	var size: Vector2 = wreck.size
	var tex: Texture2D = wreck.texture
	var fade := minf(1.0, wreck.life * 0.5)
	var settled := smoothstep(0.32, 1.1, age)
	for i in 18:
		var stone := Vector2.from_angle(i * 2.4) * size * Vector2(0.47, 0.21) * sqrt(i / 18.0)
		var p: Vector2 = wreck.pos + stone * settled - Vector2(0, size.y * 0.23)
		p.y -= (24 + 8 * (i % 5)) * 4.0 * settled * (1.0 - settled)
		var edge := Vector2(5 + i % 7, 2 + i % 3)
		layer.draw_rect(Rect2(p, edge + Vector2(1, 3)), Color("29231f", fade * settled))
		layer.draw_rect(Rect2(p, edge), Color("857568", fade * settled))
	# The roof and facade fall in sections, each landing on the original footprint.
	for i in 6:
		var t := clampf((age - absf(i - 2.5) * 0.065) / 0.54, 0.0, 1.0)
		var drop := t * t
		var width := size.x / 6.0
		var offset := Vector2((i - 2.5) * width * (1.0 + 0.12 * drop), -size.y * (i % 3) * 0.055 * drop)
		var height := size.y * (1.0 - drop * (0.86 + (i % 2) * 0.06))
		layer.draw_set_transform_matrix(RTSCamera.sprite_transform(wreck.pos + offset, drop * (i - 2.5) * 0.18))
		var src := Rect2(tex.get_width() * i / 6.0, 0, tex.get_width() / 6.0, tex.get_height() * height / size.y)
		var color := Color.WHITE.lerp(Color("655449"), t)
		color.a = fade
		layer.draw_texture_rect_region(tex, Rect2(-width * 0.5, -height * RTSCamera.DEPTH, width, height * RTSCamera.DEPTH), src, color)
	layer.draw_set_transform(Vector2.ZERO)

static func draw_fall(layer: Node2D, plane: Dictionary) -> void:
	var t: float = 1.0 - plane.life / plane.duration
	var pos: Vector2 = plane.pos.lerp(plane.end, t)
	var center := pos + Vector2.UP * float(plane.height) * (1.0 - t * t)
	var size := Vector2.ONE * float(plane.width)
	var spin := 1 if plane.end.x >= plane.pos.x else -1
	var src := SpriteAtlas.fleet_frame(posmod(plane.heading + spin * int(24 * t * t), SpriteAtlas.HEADINGS), plane.texture.get_width() / 8)
	var roll := t * t * (1.1 if plane.end.x >= plane.pos.x else -1.1)
	layer.draw_set_transform_matrix(RTSCamera.sprite_transform(pos, roll))
	layer.draw_texture_rect_region(plane.texture, Rect2(-size * 0.5, size), src, Color(0.03,0.02,0.01,0.25 + t * 0.3))
	layer.draw_set_transform(Vector2.ZERO)
	for j in 7:
		var lag := j * 0.055
		var age := t - lag
		if age < 0: break
		var trail: Vector2 = plane.pos.lerp(plane.end, age) + Vector2.UP * lag * 29.0
		trail.y -= plane.height * (1.0 - age * age)
		var puff := Vector2(1, 1.0 / RTSCamera.DEPTH) * (17 + lag * 76)
		layer.draw_texture_rect_region(NAVAL_FX, Rect2(trail - puff * 0.5, puff), Rect2(640,800,160,160), Color(0.29,0.25,0.23,0.93 - lag * 2))
	layer.draw_set_transform_matrix(RTSCamera.sprite_transform(center, roll))
	layer.draw_texture_rect_region(plane.texture, Rect2(-size * 0.5, size), src, Color.WHITE.lerp(Color("885748"), t))
	layer.draw_set_transform(Vector2.ZERO)
	draw_frame(layer, center, plane.width * 0.5, 24 + int(t * 19) % 9, 0.82)

static func draw_sinking(layer: Node2D, wreck: Dictionary) -> void:
	var age: float = 12.6 - wreck.life
	var t := minf(1, age / 2.6)
	var opacity := t * minf(1, wreck.life / 3)
	for i in 7:
		var dir := Vector2.from_angle(i * 2.4)
		var p: Vector2 = wreck.pos + dir * (i * 4 + age) + Vector2(age * 1.4, sin(age * 3 + i))
		layer.draw_circle(p, (12 + i) * t, Color("182330", opacity * 0.34))
		layer.draw_arc(p, (12 + i) * t, 2.9, 4.5, 8, Color("8684ab", opacity * 0.54), 1.0)
		layer.draw_line(p, p + dir * 7, Color("594b3f", opacity), 3.0)
	if t >= 1: return
	var depth := smoothstep(0.08, 0.95, t)
	var size := Vector2.ONE * float(wreck.width)
	var src := SpriteAtlas.fleet_frame(wreck.heading, wreck.texture.get_width() / 8)
	var top: float = (-size.y * 0.5 - wreck.lift * RTSCamera.DEPTH) * (1.0 - depth)
	var fraction := minf(1.0, (size.y * 0.22 - top) / size.y) * (1.0 - smoothstep(0.7, 1.0, t))
	var tilt := cos(wreck.heading * TAU / SpriteAtlas.HEADINGS) * depth * 0.42
	layer.draw_set_transform_matrix(RTSCamera.sprite_transform(wreck.pos, tilt))
	src.size.y *= fraction
	var color := Color.WHITE.lerp(Color("315462"), depth)
	layer.draw_texture_rect_region(wreck.texture, Rect2(-size.x * 0.5, top, size.x, size.y * fraction), src, Color(color, 1.0 - depth * depth))
	layer.draw_set_transform(Vector2.ZERO)
	for i in 3:
		var ripple := fposmod(t * 2.0 + i / 3.0, 1.0)
		layer.draw_arc(wreck.pos, size.x * (0.15 + ripple * 0.6), 0, TAU, 36, Color(0.7,0.95,1,(1.0 - ripple) * (1.0 - t) * 0.85), 2.3)

	for i in 7:
		var dir := Vector2.from_angle(i * 2.4)
		var pos: Vector2 = wreck.pos + dir * size.x * (0.10 + t * 0.38) + Vector2(0, 1.8 * sin(i + t * 12))
		layer.draw_line(pos, pos + dir.orthogonal() * (3 + i), Color(Color("513e32"), sin(t * PI)), 3.0)

static func light_cone(layer: Node2D, origin: Vector2, axis: Vector2, reach: float, tint: Color) -> void:
	var side := axis.orthogonal()
	var end := origin + axis * reach
	var width := side * reach * 0.22
	layer.draw_polygon([origin - side * 2, end - width, end + width, origin + side * 2],
		[tint, Color(tint, 0), Color(tint, 0), tint])
	var radius := Vector2.ONE * reach * 0.28
	layer.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(origin.lerp(end, 0.72) - radius, radius * 2), false, tint)
	layer.draw_circle(origin, 1.8, Color("ffedb8"))

static func draw_surface(fx: Node2D) -> void:
	var surface: Node2D = fx._surface
	var vis: Rect2 = fx._visible_rect(220.0)
	if fx._sky() == fx.world_ref.weather.NIGHT:
		for u in fx.world_ref.unit_layer._nearby:
			if not is_instance_valid(u) or not u.visible or not u.is_alive or u.cloaked or u.is_infantry or u._is_air_def or u._is_drone or u._is_naval: continue
			if not vis.has_point(u.position) or not fx.world_ref.fog_of_war.is_world_visible(u.position): continue
			var axis := Vector2.from_angle(u._hull_angle)
			for sign_side in [-1.0, 1.0]:
				var bulb: Vector2 = u.position + u._exit_offset + (axis * 0.36 + axis.orthogonal() * float(sign_side) * 0.115) * u._visual_width
				light_cone(surface, bulb, axis, 68, Color("ffdf8d65"))
	var soil: Color = GameData.WorldDefs.LANDSCAPES[fx.world_ref.battle_map.map_id][1]
	var dust := soil.lerp(Color("f9e4c1"), 0.44)
	var track := soil.darkened(0.68)
	for zone in fx._fallout:
		if not vis.has_point(zone.center): continue
		var strength: float = zone.left / FALLOUT_SECONDS
		var radius := BLAST_RADIUS * sqrt(strength)
		surface.draw_circle(zone.center, radius, Color(0.57, 0.94, 0.14, 0.24 * strength))
		surface.draw_arc(zone.center, radius, 0, TAU, 64, Color(0.76, 1, 0.2, 0.75 * sqrt(strength)), 2.0)
		for i in 32:
			var offset := Vector2.from_angle(i * 2.4) * radius * sqrt(i / 32.0)
			var rise := fposmod(zone.left + i * 0.31, 1.0)
			surface.draw_circle(zone.center + offset + Vector2.UP * 18 * (1 - rise), 2.5, Color(0.8, 1, 0.28, rise * strength))
	var treads := PackedVector2Array()
	var colors := PackedColorArray()
	for mark in fx._tracks:
		if not vis.has_point(mark.pos): continue
		if mark.has("wake"):
			var spread: Vector2 = mark.pos.direction_to(mark.end).orthogonal() * (2.0 + 13 * (0.48 - mark.life))
			for side in [-1, 1]:
				var shift := spread * float(side)
				surface.draw_line(mark.pos + shift, mark.end + shift, Color("c4faff", mark.life * 1.6), 2.4)
			surface.draw_circle(mark.pos, 1.5, Color("efffff", mark.life))
			continue
		var age: float = mark.get("duration", 0.46) - mark.life
		var snow: bool = mark.get("snow", false)
		if age < 0.46:
			var t := age / 0.46
			var size := Vector2(1, 1.0 / RTSCamera.DEPTH) * (13 + 21 * t)
			var center: Vector2 = mark.pos + Vector2(2, -7) * t
			if mark.has("dust"):
				center += mark.dust * (1.0 - (1.0 - t) * (1.0 - t))
				size *= 1.55
			if snow or mark.get("mud", false):
				for side in [-1.0, 1.0]:
					var flake: Vector2 = center + mark.offset * side * (1.0 + t) + Vector2.UP * 36 * t * (1.0 - t)
					surface.draw_circle(flake, 2.3, Color(Color.WHITE if snow else Color("673b21"), 1 - t))
					if not snow: surface.draw_circle(flake + Vector2(side * 5, -6) * t, 1.3, Color("482c1a", 1 - t))
			surface.draw_texture_rect_region(NAVAL_FX, Rect2(center - size * 0.5, size), Rect2(640,800,160,160), Color(Color.WHITE if snow else dust, 0.58 * (1 - t)))
		if not mark.heavy: continue
		var tint := Color(Color("496889") if snow else track, minf(0.38, mark.life * 0.16))
		treads.append(mark.pos + mark.offset)
		treads.append(mark.end + mark.offset)
		treads.append(mark.pos - mark.offset)
		treads.append(mark.end - mark.offset)
		colors.append(tint)
		colors.append(tint)
	if not treads.is_empty(): surface.draw_multiline_colors(treads, colors, 4.0)
	for wreck in fx._wrecks:
		if not vis.has_point(wreck.pos): continue
		if wreck.has("branch"):
			draw_fallen_tree(surface, wreck)
			continue
		if wreck.has("heading"):
			draw_sinking(surface, wreck)
			continue
		if wreck.has("size"):
			draw_ruins(surface, wreck)
			if wreck.fuel and wreck.life > 2.0:
				for j in 3:
					var flame: Vector2 = wreck.pos + Vector2((j - 1) * 16, -28 - j % 2 * 12)
					draw_frame(surface, flame, 54, 25 + int(wreck.life * 13 + j * 5) % 9, minf(1, wreck.life - 2))
			continue
		var angle := smoothstep(0.0, 0.22, 2.0 - wreck.life) * 1.5 if wreck.infantry else 0.0
		var age: float = ProjectileFX.WRECK_SECONDS - wreck.life
		var heat := 1.0 - smoothstep(1.0, 10.0, age)
		var tint := Color("49423c").lerp(Color("b85c32"), heat)
		tint.a = minf(1, wreck.life)
		surface.draw_set_transform_matrix(RTSCamera.sprite_transform(wreck.pos, angle).scaled_local(wreck.scale))
		surface.draw_texture_rect_region(wreck.texture, wreck.dest, wreck.src, tint)
		surface.draw_set_transform(Vector2.ZERO)
		if wreck.has("turret"):
			var t := minf(1,age / 0.82)
			var center: Vector2 = wreck.pos + wreck.offset * t
			surface.draw_texture_rect(SpriteAtlas.ground_shadow,Rect2(center - Vector2(13,7),Vector2(26,14)),false,Color(0.04,0.03,0.02,tint.a * 0.68))
			center.y -= 108 * t * (1 - t) + 10 * (1 - t)
			surface.draw_set_transform_matrix(RTSCamera.sprite_transform(center, t * 4.8))
			var size := Vector2.ONE * float(wreck.width)
			surface.draw_texture_rect_region(wreck.turret,Rect2(-size * 0.5,size),wreck.frame,tint)
			surface.draw_set_transform(Vector2.ZERO)
		if not wreck.infantry and heat > 0:
			var frame := 4 + int(wreck.life * 11) % 3
			var size := Vector2(38,46) * (0.48 + heat * 0.52)
			surface.draw_texture_rect_region(NAVAL_FX, Rect2(wreck.pos - size * Vector2(0.5,0.76), size), Rect2(frame * 160, 480, 160, 160), Color(Color.WHITE, heat))
	for e in fx._explosions:
		if not vis.has_point(e.pos): continue
		var frac: float = 1.0 - e.life / e.max_life
		if not e.water and frac < 0.38:
			var extent := Vector2(1.22, 1.05) * float(e.size)
			surface.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(e.pos - extent, extent * 2.0), false, Color(1, 0.58, 0.17, 0.52 * (1.0 - frac / 0.38)))
		if e.water:
			draw_frame(surface, e.pos, e.size, int(frac * 24), 1.0 - smoothstep(0.46, 1.0, frac))
	for p in fx._projectiles:
		if p.type == "v3_missile" or p.type == "salvo" or p.type == "bomb":
			var ground: Vector2 = p.start.lerp(p.end, p.t) if p.type == "bomb" else p.ground_pos
			ground.x += (ground.y - p.pos.y) * 0.39
			if vis.has_point(ground):
				surface.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(ground - Vector2(9, 5), Vector2(18, 10)), false, Color("0b172575"))
		elif (p.type == "torpedo" or p.type == "depth_charge") and vis.has_point(p.pos):
			var direction: Vector2 = (p.end - p.start) * Vector2(1, RTSCamera.DEPTH)
			surface.draw_set_transform_matrix(RTSCamera.sprite_transform(p.pos, direction.angle()))
			var width := 54.0 if p.type == "torpedo" else 35.0
			surface.draw_texture_rect_region(NAVAL_FX, Rect2(-Vector2.ONE * width * 0.5, Vector2.ONE * width), Rect2(160, 800, 160, 160))
			surface.draw_set_transform(Vector2.ZERO)

static func draw_fragments(layer: Node2D, spark: Dictionary) -> void:
	var axis := Vector2.from_angle(spark.phase)
	if spark.kind == ProjectileFX.Fragment.FLARE:
		var age: float = 1.15 - spark.life
		for i in 6:
			var t := maxf(0, age - (i / 2) * 0.09)
			var velocity := -axis * (54 + 13 * i) + axis.orthogonal() * (1 if i % 2 else -1) * (94 - 9 * i)
			var head: Vector2 = spark.pos + velocity * (1.0 - exp(-2.4 * t)) * 0.55 + Vector2.DOWN * 58 * t * t
			var tail := head - (velocity * exp(-2.4 * t) + Vector2.DOWN * 90 * t) * 0.22
			layer.draw_line(tail, head, Color("ffb668", spark.life * 0.55), 2.2)
			layer.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(head - Vector2.ONE * 13, Vector2.ONE * 26), false, Color("ff862f", spark.life))
			layer.draw_circle(head, 2.4, Color("fffed2", spark.life))
		return
	if spark.kind == ProjectileFX.Fragment.BRASS:
		var t: float = 1.0 - spark.life / ProjectileFX.CASING_SECONDS
		var base: Vector2 = spark.pos + (axis.orthogonal() * 25 - axis * 13) * t + Vector2.DOWN * 12 * t
		var lift := 19 * sin(PI * minf(1, t / 0.7)) + 4 * sin(PI * maxf(0, (t - 0.7) / 0.3))
		var shell := base + Vector2.UP * lift
		var edge := Vector2.from_angle(t * 18) * 3
		layer.draw_line(base - edge, base + edge, Color("21160b85"), 2)
		layer.draw_line(shell - edge, shell + edge, Color("a36322"), 3)
		layer.draw_line(shell - edge + Vector2.UP, shell + edge + Vector2.UP, Color("ffe185"), 1.3)
		return
	var age: float = 0.37 - spark.life
	var material := Color("ffe18a")
	match spark.kind:
		ProjectileFX.Fragment.CONCRETE: material = Color("a49987")
		ProjectileFX.Fragment.WOOD: material = Color("a57542")
		ProjectileFX.Fragment.GLASS: material = Color("a6ecff")
	for j in (3 if spark.kind == ProjectileFX.Fragment.STEEL else 7):
		var dir := Vector2.from_angle(spark.phase + ((j - 1) * 0.24 if spark.kind == ProjectileFX.Fragment.STEEL else j * 2.4))
		var shard: Vector2 = spark.pos + dir * age * (52 + 12 * j) + Vector2.DOWN * age * (315 * age - 72)
		var color := Color("514739") if spark.kind == ProjectileFX.Fragment.STEEL and j == 0 else material
		var stone: bool = spark.kind == ProjectileFX.Fragment.CONCRETE
		var length := 4 if stone or j % 3 == 0 else 8
		layer.draw_line(shard, shard + dir * length, Color(color, spark.life / 0.37), 4 if stone else (1.5 if j % 3 else 2.8))

static func draw_mushroom(fx: Node2D, cloud: Dictionary) -> void:
	var age: float = ProjectileFX.CLOUD_SECONDS - cloud.life
	var r: float = cloud.radius
	var lift := 1.0 - exp(-age * 0.87)
	var top: Vector2 = cloud.pos + Vector2(age * 11, -r * 1.62 * lift)
	var opacity := smoothstep(0.12,0.65,age) * smoothstep(0,2.3,cloud.life)
	var hot := 1 - smoothstep(0.5,2.8,age)
	var tint := Color("736b68").lerp(Color("ffbc69"),hot)
	for i in 11:
		var t := (i + 0.5) / 11.0
		var p: Vector2 = cloud.pos.lerp(top,t) + Vector2.RIGHT * sin(i * 2.4 + age) * r * 0.06
		var size := Vector2.ONE * r * (0.49 + 0.45 * absf(t - 0.5)) * lift
		fx.draw_texture_rect_region(NAVAL_FX,Rect2(p - size * 0.5,size),Rect2((2 + i % 5) * 160,800,160,160),Color(tint,opacity))
	for i in 22:
		var a := i * 2.4 + age * 0.19
		var p := top + Vector2(cos(a) * 0.68,sin(a) * 0.31) * r * lift
		var size := Vector2(1.1,1.0) * r * lift * (0.82 + 0.16 * sin(i * 1.7 + age))
		var light := tint.lightened(0.32 * maxf(0,-sin(a))).darkened(0.32 * maxf(0,sin(a)))
		fx.draw_texture_rect_region(NAVAL_FX,Rect2(p - size * 0.5,size),Rect2((2 + i % 5) * 160,800,160,160),Color(light,opacity))
	if hot > 0:
		draw_frame(fx,top,r * (1.1 + lift),26 + int(age * 3.2),hot)
	if age < 0.33 and fx._visible_rect(0.0).has_point(cloud.pos):
		fx.draw_rect(fx._visible_rect(0.0),Color(1,0.98,0.89,0.82 * (1 - smoothstep(0.03,0.33,age))))

static func rocket_lift(shot: Dictionary) -> float:
	if shot.type == "rocket" and is_instance_valid(shot.attacker) and shot.attacker.entity_id in ["patriot", "hq9", "missile_battery", "type022", "type055"]:
		return 34.0
	return 0.0

static func draw_overlay(fx: Node2D) -> void:
	var vis: Rect2 = fx._visible_rect(220.0)
	for packet in fx._transfers:
		if not vis.has_point(packet.pos): continue
		var color := Color("dc88ff") if packet.gem else Color("ffc340")
		for i in 7:
			var t: float = (1.0 - packet.life / Unit.UNLOAD_SECONDS) * 1.5 - i * 0.08
			if t < 0 or t > 1: continue
			var spray := Vector2(sin(i * 5.0) * 10, -12 - i * 1.7)
			var p: Vector2 = packet.pos.lerp(packet.end, t) + spray * (4 * t * (1 - t))
			fx.draw_circle(p, 2.4, color.darkened(0.48))
			fx.draw_circle(p - Vector2(0.5,0.7), 1.6, color)
			fx.draw_circle(p - Vector2(1,1), 0.8, Color.WHITE)
	for echo in fx._echoes:
		if not vis.has_point(echo.pos): continue
		var alpha: float = echo.life / 0.42
		var spread := alpha if echo.arrival else 1.0 - alpha
		fx.draw_arc(echo.pos, 6 + 24 * spread, 0, TAU, 28, Color(0.45,1,1,alpha), 1.6)
		for i in 3:
			fx.draw_set_transform(echo.pos + Vector2.UP * spread * (i + 1) * 7, 0, echo.scale / Vector2(1, RTSCamera.DEPTH))
			fx.draw_texture_rect_region(echo.texture, echo.dest, echo.src, Color(0.31,1.65,2.2,alpha * 0.55))
		fx.draw_set_transform(Vector2.ZERO)
	for flight in fx._airlifts:
		var t := 2.2 - float(flight.life)
		var pos: Vector2 = flight.pos + Vector2((t - 0.35) * 290, -Unit.DROP_HEIGHT)
		if not vis.has_point(pos): continue
		var size := Vector2(110, 110 / RTSCamera.DEPTH)
		var opacity := smoothstep(0, 0.25, t) * smoothstep(0, 0.5, flight.life)
		var frame := SpriteAtlas.fleet_frame(0, flight.texture.get_width() / 8)
		fx.draw_texture_rect_region(flight.texture, Rect2(pos - size * 0.5, size), frame, Color(Color.WHITE, opacity))
	for plane in fx._falling:
		if vis.has_point(plane.pos): draw_fall(fx, plane)

	for m in fx._move_markers:
		var mpos: Vector2 = m["pos"]
		if not vis.has_point(mpos): continue
		var t: float = 1.0 - float(m["life"]) / float(m["max_life"])
		var alpha := 1.0 - smoothstep(0.42, 1.0, t)
		if m.patrol:
			for side in [0.0, PI]:
				var end_angle: float = side + t * PI
				var tip := mpos + Vector2.from_angle(end_angle) * 14.0
				var color := Color("62e8ff", alpha)
				fx.draw_arc(mpos, 14.0, end_angle - 2.3, end_angle, 20, color, 2.5, true)
				fx.draw_polyline([tip - Vector2.from_angle(end_angle + 0.7) * 7, tip, tip + Vector2.from_angle(end_angle - 0.7) * 7], color, 2.5, true)
			continue
		if m.attack: fx.draw_arc(mpos, 8.0 + 13.0 * (1.0 - t), 0, TAU, 36, Color("ff594c", alpha), 1.7, true)
		var col := Color("ff5843") if m.attack else Color("65ff91")
		var r := 5.0 + 15.0 * (1.0 - t) ** 3
		for i in 4:
			var dir := Vector2.from_angle(i * PI * 0.5 + (PI * 0.25 if m.attack else 0.0))
			var tip := mpos + dir * r
			var arrow := PackedVector2Array([tip + dir.rotated(-0.75) * 7, tip, tip + dir.rotated(0.75) * 7])
			fx.draw_polyline(arrow, Color(0.06, 0.10, 0.14, alpha * 0.8), 4.0, true)
			fx.draw_polyline(arrow, Color(col, alpha), 2.0, true)

	for action in fx._entries:
		var t: float = 1.0 - action.life / 0.84
		var pos: Vector2 = action.pos.lerp(action.end, smoothstep(0.0, 1.0, t) * (0.25 if action.repair else 0.84))
		var pose := SpriteAtlas.WORK + int(t * 7.0) % 2 if action.repair or action.spy else 1 + int(t * 12) % 8
		var src := Rect2(Vector2(pose, action.row) * SpriteAtlas.CREW_PX, Vector2.ONE * SpriteAtlas.CREW_PX)
		var size := Vector2(1, 1.0 / RTSCamera.DEPTH) * SpriteAtlas.INFANTRY_WIDTH
		fx.draw_texture_rect_region(action.texture, Rect2(pos - size * Vector2(0.5,0.8), size), src, Color(Color.WHITE, 1.0 - smoothstep(0.55, 1, t)))
		if action.repair and pose == SpriteAtlas.WORK: fx.draw_circle(pos + pos.direction_to(action.end) * 9.0 - Vector2(0, 8), 2, Color("ffdf81"))
	for spark in fx._sparks:
		if vis.has_point(spark.pos): draw_fragments(fx, spark)
	for sm in fx._smokes:
		if not sm.trail and sm.frame % 2 == 0 and sm.r < 7.5: continue
		var spos: Vector2 = sm["pos"]
		if not vis.has_point(spos): continue
		var a: float = clampf(float(sm["life"]) / float(sm["max_life"]), 0.0, 1.0)
		var tint: Color = sm.tint
		tint.a *= a
		var source := Rect2(Vector2(sm.frame, 5) * 160, Vector2(160, 160))
		var size := Vector2(3.5, 3.5 / RTSCamera.DEPTH) * float(sm.r)
		fx.draw_texture_rect_region(NAVAL_FX, Rect2(spos - size * 0.5, size), source, tint)

	for plane in fx.planes:
		if not plane.interceptor.is_empty() and vis.has_point(plane.interceptor.pos):
			draw_ordnance(fx, plane.interceptor.pos, plane.interceptor.pos.angle_to_point(plane.air_position()), 30.0, false)
	for p in fx._projectiles:
		var pt: String = str(p["type"])
		if pt == "torpedo" or pt == "depth_charge": continue
		var pos: Vector2 = p["pos"]
		if p.has("interceptor") and vis.has_point(p.interceptor.pos):
			draw_ordnance(fx, p.interceptor.pos, p.interceptor.pos.angle_to_point(pos), 30.0, false)
		if not vis.has_point(pos): continue
		var dir: Vector2 = ((p["end"] as Vector2) - (p["start"] as Vector2)).normalized()
		var rank: int = p.get("rank", 0)
		if rank > 0 and pt not in ["rocket", "salvo", "v3_missile"]:
			fx.draw_line(pos - dir * (8 + 5 * rank), pos, TRACERS[rank], 1.5 + rank)
		if pt == "flak":
			for side in [-1.0, 1.0]:
				var cross: Vector2 = dir.orthogonal() * side * 6.0
				fx.draw_line(pos - dir * 26.0 + cross, pos - cross * 0.5, Color("ffc465ba"), 1.4)
			fx.draw_line(pos - dir * 12.0, pos, Color("ffc465"), 2.0)
			fx.draw_circle(pos, 2.0, Color("fffad4"))
		elif pt == "v3_missile" or pt == "salvo" or pt == "rocket":
			var tangent: Vector2 = p.end - p.start - p.get("deck_offset", Vector2.ZERO)
			if pt != "rocket":
				tangent.y -= 85.0 * PI * cos(PI * p.t)
			elif is_instance_valid(p.target) and p.target is Unit and (p.target.is_air or p.target.is_parachuting()):
				tangent.y -= p.target.air_altitude
			var loft := rocket_lift(p)
			if loft > 0.0:
				pos.y -= loft * sin(p.t * PI)
				tangent.y -= loft * PI * cos(p.t * PI)
				if p.t < 0.4:
					var tail := pos - tangent.normalized() * 8
					fx.draw_line(tail, tail - tangent.normalized() * 13, Color("ff982abe"), 4)
					fx.draw_circle(tail, 2.4, Color("ffed94"))
			var width := 30.0 if pt == "rocket" else 34.0
			var prev := pos
			for j in range(1, 7):
				var dt := minf(p.t, j * 0.022 / p.dur)
				var trail := pos - tangent * dt
				if pt != "rocket" or loft > 0.0:
					trail.y += (loft if pt == "rocket" else 85.0) * (sin(PI * p.t) - sin(PI * (p.t - dt)) - dt * PI * cos(PI * p.t))
				fx.draw_line(prev, trail, Color(0.84, 0.82, 0.75, 0.46 - j * 0.07), 2 + j)
				prev = trail
				if dt >= p.t: break
			draw_ordnance(fx, pos, tangent.angle(), width, false)
		elif pt == "bomb":
			var tangent: Vector2 = p.end - p.start + Vector2.DOWN * 92.0 * p.t
			draw_ordnance(fx, pos, tangent.angle(), 23.0, true)
		elif pt == "shell" or pt == "dual_shell":
			fx.draw_line(pos - dir * 8.0, pos + dir * 1.5, Color("ffd784ed"), 2.5, true)
			if is_instance_valid(p.attacker) and p.attacker.entity_id == "type055":
				for side in [-1.0, 1.0]:
					var tracer: Vector2 = pos + dir.orthogonal() * side * 5 * (1.0 - p.t)
					fx.draw_line(tracer - dir * 11, tracer, Color("ffdf98cf"), 1.6, true)
		else:
			fx.draw_line(pos - dir * 6.0, pos, Color("ffe8ade6"), 1.6, true)

	for b in fx._beams:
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
				fx.draw_polyline(pts, Color(0.25, 0.65, 1.0, a * 0.65), float(b["width"]) * 2.2)
				fx.draw_polyline(pts, Color(0.85, 0.98, 1.0, a), float(b["width"]))
		else:
			fx.draw_line(from_p, to_p, Color(col.r, col.g, col.b, a * 0.5), float(b["width"]) * 2.2)
			fx.draw_line(from_p, to_p, Color(1.0, 1.0, 1.0, a), float(b["width"]) * 0.8)

	for e in fx._explosions:
		var epos: Vector2 = e["pos"]
		if not vis.has_point(epos) and float(e["size"]) <= 200.0: continue
		var frac: float = 1.0 - float(e["life"]) / float(e["max_life"])
		if not e.water and frac < 0.32 and e.size > 24:
			var extent := Vector2(1.32, 1.15) * float(e.size)
			fx.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(epos - extent, extent * 2.0), false, Color(1.7, 1.08, 0.39, (0.32 - frac) * 1.35))
		if e.shock and frac < 0.8:
			var wave := frac / 0.8
			var radius := ProjectileFX.wave_radius(e)
			var size := Vector2.ONE * radius * (128.0 / 58.0)
			fx.draw_texture_rect(fx._shock_tex, Rect2(epos - size * 0.5, size), false, Color(Color.WHITE, 1.0 - wave))
		if e.water:
			if e.size >= 46:
				for i in 7:
					var t := clampf(frac * 1.38 - (i % 3) * 0.058, 0, 1)
					var spray := Vector2((i - 3) * 0.12 * t, -(1.0 - absf(i - 3) * 0.17) * 3.9 * t * (1 - t)) * float(e.size)
					fx.draw_line(epos + spray * 0.5, epos + spray, Color("c3f5ff", 0.65 * (1 - t)), 3.5)
					fx.draw_circle(epos + spray, 2.5, Color("edffff", 1 - t))
			frac *= 1.85
		elif e.shock and e.size > 76 and e.max_life >= 0.48:
			for i in 2:
				var t := frac * 1.8 - 0.38 - i * 0.33
				if t >= 0 and t < 1:
					var offset := Vector2.from_angle(epos.x + i * 3.14) * float(e.size) * 0.23
					draw_frame(fx, epos + offset, e.size * 0.56, 24 + int(t * 16), 1.0 - t)
		if frac < 1.0:
			var center: Vector2 = epos + Vector2.UP * 8.0 if e.water else epos
			var width: float = e.size * 0.85 if e.water else e.size
			draw_frame(fx, center, width, 24 + int(frac * 16), 1.0 - smoothstep(0.32, 1.0, frac))

	for cloud in fx._mushrooms:
		if vis.grow(cloud.radius).has_point(cloud.pos): draw_mushroom(fx,cloud)
	for n in fx._nukes:
		var t: Vector2 = n["target"]
		var rem: float = float(n["timer"])
		var pulse: float = 0.55 + 0.45 * sin(Time.get_ticks_msec() * 0.025)
		fx.draw_arc(t, BLAST_RADIUS, 0.0, TAU, 36, Color(1.0, 0.2, 0.15, pulse * 0.8), 2.5)
		fx.draw_arc(t, 28.0, 0.0, TAU, 18, Color(1.0, 0.85, 0.2, pulse), 2.0)
		var drop_y: float = -rem * 320.0
		draw_ordnance(fx, t + Vector2(0, drop_y - 14), PI * 0.5, 53.0, false)

	for s in fx._storms:
		var c: Vector2 = fx._storm_center(s)
		fx.draw_circle(c, 120.0, Color(0.06, 0.09, 0.18, 0.32))
		fx.draw_set_transform(c + Vector2.UP * 145, 0, Vector2(1.0, 0.54))
		for i in 9:
			var puff := Vector2((i - 4) * 26.0, sin(i * 2.5 + s.duration * 2) * 19)
			fx.draw_circle(puff, 48.0 + 8 * cos(i), Color(0.09, 0.13, 0.22, 0.46))
			if s.has("repeat_at"): fx.draw_circle(puff + Vector2.DOWN * 18, 34, Color(0.43, 0.74, 1.0, 0.22))
		fx.draw_set_transform(Vector2.ZERO)

	for pop in fx._popups:
		var ppos: Vector2 = pop["pos"]
		if not vis.has_point(ppos): continue
		var a: float = clampf(float(pop["life"]) / float(pop["max_life"]), 0.0, 1.0)
		var col: Color = pop["color"]
		col.a = a
		fx.draw_string(UITheme.FONT, ppos + Vector2(-28, 0), str(pop["text"]), HORIZONTAL_ALIGNMENT_CENTER, -1, 13, col)
