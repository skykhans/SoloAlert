class_name MinimapView
extends Control
## Interactive Red Alert radar minimap with animated sweep, fog masking, unit/building dots, and click panning.

# Shared with the deployment map. Indexed by GameData.TileType.
static func terrain_colors(map_id: String) -> Array[Color]:
	var palette: Array = GameData.WorldDefs.LANDSCAPES[map_id]
	return [palette[0].darkened(0.13), palette[1], Color("888b83"), palette[2].lerp(palette[3], 0.19),
		Color("c7bd98"), Color("534f4d"), Color("ffd244"), Color("ee80ff"), Color("1a372e"),
		Color("748743"), Color("b5773b"), Color("f1f8ff"), Color("68b6dd"), Color("bec16f"),
		Color("fa5622"), palette[2]]

const _UNEXPLORED_COLOR := Color(0.025, 0.035, 0.048)
const _OUTLINE := Color("040b13")

var _color_lut := PackedInt32Array()

var world_ref: BattleWorld = null
var _map_img: Image
var _map_tex: ImageTexture
var _pixels: PackedByteArray
var _last_map_ver: int = -1
var _last_fog_ver: int = -1
var _last_fog_enabled: bool = true
var _radar_tick := 0.0
var _refresh_timer: float = 0.0
var _sweep_angle: float = 0.0
var _dragging: bool = false

func _build_luts(map_id: String) -> void:
	var colors := terrain_colors(map_id)
	var tile_count := colors.size()
	_color_lut.resize(3 * tile_count)
	var unexp := _UNEXPLORED_COLOR.to_abgr32()
	for t in range(tile_count):
		var base: Color = colors[t].darkened(0.31)
		if t == GameData.TileType.ORE: base = Color("d99525")
		if t == GameData.TileType.GEM: base = Color("cb64da")
		_color_lut[t] = unexp
		_color_lut[tile_count + t] = base.darkened(0.48).to_abgr32()
		_color_lut[2 * tile_count + t] = base.to_abgr32()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	custom_minimum_size = Vector2(224, 212)
	clip_contents = true
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_STOP

func set_world(w: BattleWorld) -> void:
	world_ref = w
	var side := w.battle_map.side
	_pixels.resize(side * side * 4)
	_map_img = Image.create(side, side, false, Image.FORMAT_RGBA8)
	_map_tex = ImageTexture.create_from_image(_map_img)
	_build_luts(w.battle_map.map_id)
	_dragging = false
	_last_map_ver = -1
	_last_fog_ver = -1
	_refresh_pixels(true)

func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_sweep_angle = fmod(_sweep_angle + delta * 1.5, TAU)
	_refresh_timer += delta
	if _refresh_timer >= 0.16:
		_refresh_timer = 0.0
		if world_ref != null and not world_ref.team_state.is_empty() and (world_ref.spectating or world_ref.is_radar_online(GameData.Team.PLAYER)):
			_refresh_pixels()
	_radar_tick += delta
	if _radar_tick >= 1.0 / 15.0:
		_radar_tick = fmod(_radar_tick, 1.0 / 15.0)
		queue_redraw()

func _notification(what: int) -> void:
	if what == NOTIFICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_dragging = false

func _interactive() -> bool:
	return world_ref != null and not world_ref.match_ended and (world_ref.spectating or world_ref.is_radar_online(GameData.Team.PLAYER))

func _get_cursor_shape(_at_position: Vector2) -> int:
	return CURSOR_POINTING_HAND if _interactive() else CURSOR_ARROW

func _gui_input(event: InputEvent) -> void:
	if not _interactive():
		_dragging = false
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.alt_pressed and mb.pressed:
			world_ref.request_support(_local_to_world(mb.position))
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed and not world_ref.issue_map_target(_local_to_world(mb.position), mb.shift_pressed)
			if _dragging:
				_pan_camera_to_local(mb.position)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_dragging = false
			if world_ref.cursor_mode != BattleWorld.CursorMode.NORMAL:
				world_ref.cancel_action()
				return
			var wp := _local_to_world(mb.position)
			world_ref.handle_click(wp, mb.shift_pressed, true)
	elif event is InputEventMouseMotion and _dragging:
		_pan_camera_to_local((event as InputEventMouseMotion).position)

func _local_to_world(local_pos: Vector2) -> Vector2:
	var nx: float = clampf(local_pos.x / maxf(1.0, size.x), 0.0, 1.0)
	var ny: float = clampf(local_pos.y / maxf(1.0, size.y), 0.0, 1.0)
	return Vector2(nx * world_ref.battle_map.side * GameData.TILE_SIZE, ny * world_ref.battle_map.side * GameData.TILE_SIZE)

func _pan_camera_to_local(local_pos: Vector2) -> void:
	if world_ref != null and world_ref.camera != null:
		world_ref.camera.jump_to(_local_to_world(local_pos))
		queue_redraw()

func _refresh_pixels(force := false) -> void:
	if world_ref == null or world_ref.battle_map == null or world_ref.fog_of_war == null:
		return
	var bmap: BattleMap = world_ref.battle_map
	var fog: FogOfWar = world_ref.fog_of_war
	var fog_on: bool = fog.fog_enabled
	if not force and bmap.version == _last_map_ver and fog.version == _last_fog_ver and fog_on == _last_fog_enabled:
		return
	_last_map_ver = bmap.version
	_last_fog_ver = fog.version
	_last_fog_enabled = fog_on

	var w: int = world_ref.battle_map.side
	var h: int = world_ref.battle_map.side
	var total: int = w * h
	var grid := bmap.grid
	var fog_state: PackedByteArray = fog.state
	var lut: PackedInt32Array = _color_lut
	var stride: int = GameData.TileType.size()
	if grid.size() < total or fog_state.size() < total:
		return

	if fog_on:
		for i in range(total):
			_pixels.encode_u32(i << 2, lut[fog_state[i] * stride + grid[i]])
	else:
		var vis_off: int = 2 * stride
		for i in range(total):
			_pixels.encode_u32(i << 2, lut[vis_off + grid[i]])
	# Dither deposits only, preserving the visibility of each cell.
	for cell: Vector2i in bmap.ore_amounts:
		if (cell.x + cell.y) % 2 == 0: continue
		var idx := cell.y * w + cell.x
		var visibility := fog_state[idx] if fog_on else 2
		if visibility == 0: continue
		var shade := Color("744417") if grid[idx] == GameData.TileType.ORE else Color("642970")
		if visibility == 1: shade = shade.darkened(0.48)
		_pixels.encode_u32(idx << 2, shade.to_abgr32())
	_map_img.set_data(w, h, false, Image.FORMAT_RGBA8, _pixels)
	_map_tex.update(_map_img)

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.03, 0.04, 0.06))
	if world_ref == null or world_ref.team_state.is_empty():
		return

	var faction := world_ref.get_team_faction(0)
	var scan := Color("72ffcf") if faction == "china" else GameData.FACTIONS[faction].accent as Color
	if not (world_ref.spectating or world_ref.is_radar_online(GameData.Team.PLAYER)):
		var center := size * 0.5
		var ink := Color(scan, 0.24)
		draw_rect(Rect2(Vector2.ZERO, size), Color("0a1c20"))
		for i in range(-6,7):
			var offset := i * 18.0
			draw_line(center + Vector2(offset,-110), center + Vector2(offset,110), ink)
			draw_line(center + Vector2(-112,offset), center + Vector2(112,offset), ink)
		for radius in [36, 72, 100]: draw_arc(center, radius, 0, TAU, 96, ink, 1.5, true)
		for i in 60:
			var ray := Vector2.from_angle(i * TAU / 60)
			draw_line(center + ray * (92 if i % 5 == 0 else 97), center + ray * 100, Color(scan, 0.52), 1, true)
		var seal := SpriteAtlas.get_faction_crest(world_ref.get_team_faction(0))
		draw_texture_rect(seal, Rect2(center - Vector2(39,74), Vector2(78,78)), false, Color("ffffffd0"))
		for y in range(0, int(size.y), 3): draw_line(Vector2(0,y), Vector2(size.x,y), Color("01070841"))
		draw_rect(Rect2(0, center.y+8, size.x, 55), Color("061014df"))
		draw_string(UITheme.get_bold_font(), Vector2(0,center.y+30), tr("RADAR_UNAVAILABLE"), HORIZONTAL_ALIGNMENT_CENTER, size.x, 16, Color("ffbc62"))
		var source: String = GameData.BUILDINGS[GameData.FACTIONS[world_ref.get_team_faction(0)].radar].name
		var hint := tr("RADAR_LOW_POWER") if world_ref.has_tech_requirements(0, ["radar"]) else tr("RADAR_BUILD") % source
		if world_ref.team_state[0].blackout > 0.0:
			hint = tr("RADAR_BLACKOUT")
		elif world_ref.team_state[0].radar_jam > 0.0:
			hint = tr("RADAR_JAMMED")
		draw_string(UITheme.FONT, Vector2(12, center.y + 52), hint, HORIZONTAL_ALIGNMENT_CENTER, size.x - 24, 12, Color(0.65, 0.72, 0.78))
		draw_rect(Rect2(Vector2.ZERO, size), Color("436664"), false, 2.0)
		return

	draw_texture_rect(_map_tex, Rect2(Vector2.ZERO, size), false)
	for i in range(1, 8):
		var grid := size * (i / 8.0)
		draw_line(Vector2(grid.x, 0), Vector2(grid.x, size.y), Color(scan, 0.09))
		draw_line(Vector2(0, grid.y), Vector2(size.x, grid.y), Color(scan, 0.09))
	var sx: float = size.x / float(world_ref.battle_map.side * GameData.TILE_SIZE)
	var sy: float = size.y / float(world_ref.battle_map.side * GameData.TILE_SIZE)
	var tile_sx: float = GameData.TILE_SIZE * sx
	var tile_sy: float = GameData.TILE_SIZE * sy

	# Draw buildings
	for b in world_ref.buildings:
		if b.is_alive and b.entity_id in GameData.POWER_COOLDOWNS and not world_ref.allied(0, b.team):
			draw_arc(b.position * Vector2(sx,sy), 6, 0, TAU, 16, Color.ORANGE_RED, 2)
		if not b.is_alive or not b.visible:
			continue
		var r := Rect2(
			Vector2(b.grid_origin.x * tile_sx, b.grid_origin.y * tile_sy).round(),
			Vector2(maxf(3.0, b.grid_size.x * tile_sx), maxf(3.0, b.grid_size.y * tile_sy)).round()
		)
		if b.entity_id == "con_yard":
			draw_rect(r.grow(2), Color.WHITE)
		draw_rect(r.grow(1), _OUTLINE)
		draw_rect(r, b.get_team_color())

	# Draw units
	var scale_to_map := Vector2(sx, sy)
	var battles := {}
	for u in world_ref.units:
		if not u.is_alive or not u.visible:
			continue
		var team_idx: int = u.team
		if (u.cloaked or u._is_submerged or not u.disguise.is_empty()) and u.hidden_from(0):
			if u.disguise.is_empty(): continue
			team_idx = int(u.disguise.team)
		var dot_col: Color = GameData.COLORS[world_ref.color_index(team_idx)]
		var point := (u.position * scale_to_map).round()
		if u._hit_flash > 0.0 and team_idx == u.team:
			var zone := Vector2i(point / 15.0)
			if not battles.has(zone): battles[zone] = point
		if u.is_air:
			var wings := PackedVector2Array([point + Vector2(-3, 2), point + Vector2(0, -2), point + Vector2(3, 2)])
			draw_polyline(wings, _OUTLINE, 4)
			draw_polyline(wings, dot_col, 2)
		elif u._is_naval:
			draw_rect(Rect2(point - Vector2(4, 2), Vector2(9, 5)), _OUTLINE)
			draw_rect(Rect2(point - Vector2(3, 1), Vector2(7, 3)), dot_col)
		elif u.is_infantry:
			draw_circle(point, 2.75, _OUTLINE)
			draw_circle(point, 1.75, dot_col)
		elif u.can_harvest:
			draw_circle(point, 4.5, _OUTLINE)
			draw_arc(point, 3, 0, TAU, 5, dot_col, 2)
		else:
			draw_rect(Rect2(point - Vector2(3, 3), Vector2(6, 6)), _OUTLINE)
			draw_rect(Rect2(point - Vector2(2, 2), Vector2(4, 4)), dot_col)
	for center: Vector2 in battles.values():
		draw_arc(center, 7.0, 0, TAU, 16, Color("ffb04dc4"), 1.6)

	for item in world_ref.events.crates:
		var crate := (Vector2(item.pos) * scale_to_map).round()
		draw_rect(Rect2(crate - Vector2(3, 3), Vector2(7, 7)), _OUTLINE)
		draw_rect(Rect2(crate - Vector2(2, 0), Vector2(5, 1)), Color.WHITE)
		draw_rect(Rect2(crate - Vector2(0, 2), Vector2(1, 5)), Color.WHITE)
	if faction == "china":
		var y := size.y * _sweep_angle / TAU
		for step in 5:
			draw_line(Vector2(0,y), Vector2(size.x,y), Color(scan, 0.22 / (step + 1)), 2)
			y -= 2.0
	else:
		var center := size * 0.5
		var angle := snappedf(_sweep_angle, PI / 36.0) if faction == "soviet" else _sweep_angle
		var beam := Vector2.from_angle(angle) * size.length() * 0.55
		draw_polygon([center, center + beam, center + beam.rotated(-0.36)],
				[Color(scan, 0.09), Color(scan, 0.15), Color(scan, 0.0)])
		draw_line(center, center + beam, Color(scan, 0.33), 1.5)

	# Under-attack pulsing tactical ping
	for point: Vector2 in world_ref.base_alerts:
		var ping := point * Vector2(sx, sy)
		var direction: Vector2 = world_ref.base_alerts[point].direction
		var tint := Color("ff714d", 0.78 + 0.22 * sin(world_ref.elapsed_time * 7.0))
		draw_arc(ping, 6, 0, TAU, 20, tint, 2.0)
		if direction == Vector2.ZERO: continue
		var tip := ping + direction * 8
		draw_line(tip, ping + direction * 23, tint, 2.5)
		draw_polyline([tip + direction.rotated(-0.62) * 8, tip, tip + direction.rotated(0.62) * 8], tint, 2.5)
	if world_ref.alert_ping_timer > 0.0 and world_ref.last_alert_pos != Vector2.ZERO:
		var ap := Vector2(world_ref.last_alert_pos.x * sx, world_ref.last_alert_pos.y * sy)
		var pulse_t: float = fmod(Time.get_ticks_msec() * 0.003, 1.0)
		var pr: float = lerpf(4.0, 18.0, pulse_t)
		draw_arc(ap, pr, 0.0, TAU, 18, Color(1.0, 0.22, 0.18, 1.0 - pulse_t), 2.0)
		draw_circle(ap, 2.5, Color(1.0, 0.25, 0.20))

	if world_ref.rally_seconds > 0:
		draw_arc(world_ref.rally_ping * Vector2(sx,sy), 7, 0, TAU, 16, Color.AQUAMARINE, 2)
	# Draw camera viewport rect
	if world_ref.camera != null:
		var vp_size: Vector2 = world_ref.get_viewport_rect().size / world_ref.camera.zoom
		var cam_pos: Vector2 = world_ref.camera.position
		var tl: Vector2 = (cam_pos - vp_size * 0.5)
		var field_width := vp_size.x - RTSCamera.SIDEBAR_WIDTH / world_ref.camera.zoom.x
		var vr := Rect2(Vector2(tl.x * sx, tl.y * sy), Vector2(field_width * sx, vp_size.y * sy))
		draw_rect(vr, Color(0.98, 0.98, 0.98, 0.92), false, 1.4)

	draw_rect(Rect2(Vector2.ZERO, size), Color(0.26, 0.54, 0.72), false, 2.0)
