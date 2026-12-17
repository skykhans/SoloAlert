class_name MinimapView
extends Control
## Interactive Red Alert radar minimap with animated sweep, fog masking, unit/building dots, and click panning.

var world_ref: BattleWorld = null
var _map_img: Image
var _map_tex: ImageTexture
var _refresh_timer: float = 0.0
var _sweep_angle: float = 0.0
var _dragging: bool = false
var _ui_font: Font

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	custom_minimum_size = Vector2(246, 224)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_ui_font = UITheme.get_system_font()
	_map_img = Image.create(GameData.MAP_WIDTH, GameData.MAP_HEIGHT, false, Image.FORMAT_RGBA8)
	_map_img.fill(Color(0.05, 0.07, 0.09))
	_map_tex = ImageTexture.create_from_image(_map_img)

func set_world(w: BattleWorld) -> void:
	world_ref = w
	_dragging = false
	_refresh_pixels()

func _process(delta: float) -> void:
	_sweep_angle = fmod(_sweep_angle + delta * 1.5, TAU)
	_refresh_timer += delta
	if _refresh_timer >= 0.16:
		_refresh_timer = 0.0
		_refresh_pixels()
	queue_redraw()

func _notification(what: int) -> void:
	if what in [NOTIFICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_dragging = false

func _gui_input(event: InputEvent) -> void:
	if world_ref == null or world_ref.battle_map == null:
		return
	if world_ref.match_ended or not world_ref.is_radar_online(GameData.Team.PLAYER):
		_dragging = false
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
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
	return Vector2(nx * GameData.MAP_WIDTH * GameData.TILE_SIZE, ny * GameData.MAP_HEIGHT * GameData.TILE_SIZE)

func _pan_camera_to_local(local_pos: Vector2) -> void:
	if world_ref != null and world_ref.camera != null:
		world_ref.camera.jump_to(_local_to_world(local_pos))
		queue_redraw()

func _refresh_pixels() -> void:
	if world_ref == null or world_ref.battle_map == null or world_ref.fog_of_war == null:
		return
	var bmap: BattleMap = world_ref.battle_map
	var fog: FogOfWar = world_ref.fog_of_war
	var w: int = GameData.MAP_WIDTH
	var h: int = GameData.MAP_HEIGHT

	for y in range(h):
		for x in range(w):
			var vis: int = fog.get_cell_vis(x, y)
			if vis == FogOfWar.Vis.UNEXPLORED:
				_map_img.set_pixel(x, y, Color(0.025, 0.035, 0.048))
				continue
			var t: int = bmap.get_tile(Vector2i(x, y))
			var col := Color(0.14, 0.25, 0.12)
			match t:
				GameData.TileType.DIRT:
					col = Color(0.28, 0.23, 0.16)
				GameData.TileType.ROAD:
					col = Color(0.24, 0.25, 0.28)
				GameData.TileType.WATER:
					col = Color(0.09, 0.25, 0.45)
				GameData.TileType.BRIDGE:
					col = Color(0.48, 0.48, 0.52)
				GameData.TileType.CLIFF:
					col = Color(0.38, 0.35, 0.32)
				GameData.TileType.ORE:
					col = Color(0.92, 0.74, 0.16)
				GameData.TileType.GEM:
					col = Color(0.86, 0.32, 0.96)
				GameData.TileType.TREE:
					col = Color(0.08, 0.18, 0.08)
			if vis == FogOfWar.Vis.SHROUD:
				col = col.darkened(0.48)
			_map_img.set_pixel(x, y, col)
	_map_tex.update(_map_img)

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.03, 0.04, 0.06))
	if world_ref == null or world_ref.team_state.is_empty():
		return

	if not world_ref.is_radar_online(GameData.Team.PLAYER):
		for y in range(0, int(size.y), 4):
			var shade: float = 0.06 + 0.035 * sin(float(y) * 0.45 + Time.get_ticks_msec() * 0.008)
			draw_rect(Rect2(0, y, size.x, 2), Color(shade, shade + 0.015, shade + 0.03))
		draw_arc(size * 0.5, 42.0, 0.0, TAU, 24, Color(0.55, 0.20, 0.18, 0.35), 1.5)
		draw_string(_ui_font, Vector2(18, size.y * 0.46), "雷达离线 // NO RADAR", HORIZONTAL_ALIGNMENT_CENTER, size.x - 36, 14, Color(0.95, 0.36, 0.30))
		var source := "空指部" if world_ref.get_team_faction(0) == "allied" else "雷达站"
		var hint := "电力不足，请增加供电" if world_ref.has_tech_requirements(0, ["radar"]) else "需建造并供电 [%s]" % source
		if world_ref.team_state[0].blackout > 0.0:
			hint = "电网遭渗透 · %d 秒" % ceili(world_ref.team_state[0].blackout)
		elif world_ref.team_state[0].radar_jam > 0.0:
			hint = "雷达受干扰 · %d 秒" % ceili(world_ref.team_state[0].radar_jam)
		draw_string(_ui_font, Vector2(12, size.y * 0.57), hint, HORIZONTAL_ALIGNMENT_CENTER, size.x - 24, 12, Color(0.65, 0.72, 0.78))
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.28, 0.33, 0.40), false, 2.0)
		return

	draw_texture_rect(_map_tex, Rect2(Vector2.ZERO, size), false)
	var sx: float = size.x / float(GameData.MAP_WIDTH * GameData.TILE_SIZE)
	var sy: float = size.y / float(GameData.MAP_HEIGHT * GameData.TILE_SIZE)

	# Draw buildings
	for b in world_ref.buildings:
		if not is_instance_valid(b) or not b.is_alive or not b.visible:
			continue
		var col: Color = b.get_team_color()
		var r := Rect2(
			Vector2(b.grid_origin.x * GameData.TILE_SIZE * sx, b.grid_origin.y * GameData.TILE_SIZE * sy),
			Vector2(maxf(3.0, b.grid_size.x * GameData.TILE_SIZE * sx), maxf(3.0, b.grid_size.y * GameData.TILE_SIZE * sy))
		)
		draw_rect(r, col)

	# Draw units
	for u in world_ref.units:
		if not is_instance_valid(u) or not u.is_alive or not u.visible:
			continue
		var color: Color = u.get_team_color()
		if u.hidden_from(0):
			if u.disguise.is_empty(): continue
			color = GameData.COLORS[u.disguise.team]
		var p := Vector2(u.global_position.x * sx, u.global_position.y * sy)
		draw_rect(Rect2(p - Vector2(1.5, 1.5), Vector2(3.0, 3.0)), color.lightened(0.28))

	for item in world_ref.events.crates:
		draw_circle(item.pos * Vector2(sx,sy), 2.5, Color.GOLD)
	# Subtle rotating radar scan beam
	var center := size * 0.5
	var scan_len: float = size.length() * 0.55
	draw_line(center, center + Vector2.from_angle(_sweep_angle) * scan_len, Color(0.25, 0.95, 0.55, 0.20), 1.5)

	# Under-attack pulsing tactical ping
	if world_ref.alert_ping_timer > 0.0 and world_ref.last_alert_pos != Vector2.ZERO:
		var ap := Vector2(world_ref.last_alert_pos.x * sx, world_ref.last_alert_pos.y * sy)
		var pulse_t: float = fmod(Time.get_ticks_msec() * 0.003, 1.0)
		var pr: float = lerpf(4.0, 18.0, pulse_t)
		draw_arc(ap, pr, 0.0, TAU, 18, Color(1.0, 0.22, 0.18, 1.0 - pulse_t), 2.0)
		draw_circle(ap, 2.5, Color(1.0, 0.25, 0.20))

	# Draw camera viewport rect
	if world_ref.camera != null:
		var vp_size: Vector2 = world_ref.get_viewport_rect().size / world_ref.camera.zoom
		var cam_pos: Vector2 = world_ref.camera.position
		var tl: Vector2 = (cam_pos - vp_size * 0.5)
		var vr := Rect2(Vector2(tl.x * sx, tl.y * sy), Vector2(vp_size.x * sx, vp_size.y * sy))
		draw_rect(vr, Color(0.98, 0.98, 0.98, 0.92), false, 1.4)

	draw_rect(Rect2(Vector2.ZERO, size), Color(0.26, 0.54, 0.72), false, 2.0)
