class_name RTSCamera
extends Camera2D
## Smooth RTS camera supporting Arrow panning, middle-drag, edge scroll, zoom, and screen shake.

const MIN_ZOOM: float = 0.55
const MAX_ZOOM: float = 2.6
const DEPTH := 0.72
const FIELD_ZOOM := Vector2(1.12, 1.12 * DEPTH)
const PAN_SPEED: float = 820.0
const EDGE_MARGIN: float = 14.0
const SIDEBAR_WIDTH: float = 304.0

var world_bounds: Vector2 = Vector2.ONE * GameData.MAP_WIDTH * GameData.TILE_SIZE
var edge_scroll_enabled: bool = true
var _middle_dragging: bool = false
var _right_down := false
var _right_dragging := false
var _right_origin := Vector2.ZERO
var _shake_strength: float = 0.0

func _ready() -> void:
	make_current()
	position_smoothing_enabled = false

func configure_bounds(size: Vector2) -> void:
	world_bounds = size
	zoom = Vector2.ONE
	_middle_dragging = false
	_right_down = false
	_shake_strength = 0.0
	offset = Vector2.ZERO
	_clamp_position()

func jump_to(world_pos: Vector2) -> void:
	position = world_pos
	_clamp_position()
	force_update_scroll()

func add_shake(amount: float) -> void:
	_shake_strength = minf(24.0, _shake_strength + amount)

func handle_camera_input(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			var click := _right_down and not mb.pressed and not _right_dragging
			_right_down = mb.pressed
			_right_dragging = false
			_right_origin = mb.position
			return click
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_middle_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom_at_cursor(1.12, mb.position)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_at_cursor(1.0 / 1.12, mb.position)
	elif event is InputEventMouseMotion and (_middle_dragging or _right_down):
		var movement: Vector2 = event.relative
		if _right_down and not _right_dragging:
			movement = event.position - _right_origin
			if movement.length_squared() < 25.0: return false
			_right_dragging = true
		jump_to(position - movement / zoom)
	return false

func _notification(what: int) -> void:
	if what in [NOTIFICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_middle_dragging = false
		_right_down = false
		_right_dragging = false

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_MIDDLE and not mb.pressed:
			_middle_dragging = false

func _zoom_at_cursor(factor: float, cursor: Vector2) -> void:
	var old_zoom := zoom.x
	var new_zoom := clampf(old_zoom * factor, MIN_ZOOM, MAX_ZOOM)
	if is_equal_approx(old_zoom, new_zoom): return
	var target := zoom * (new_zoom / old_zoom)
	position += (cursor - get_viewport_rect().get_center()) * (Vector2.ONE / zoom - Vector2.ONE / target)
	zoom = target
	_clamp_position()
	force_update_scroll()

static func edge_direction(pixel: Vector2, size: Vector2) -> Vector2:
	if pixel.x < 0 or pixel.y < 0 or pixel.x > size.x or pixel.y > size.y: return Vector2.ZERO
	var direction := Vector2.ZERO
	if pixel.x < EDGE_MARGIN: direction.x = -1
	elif pixel.x > size.x - EDGE_MARGIN: direction.x = 1
	if pixel.y < EDGE_MARGIN: direction.y = -1
	elif pixel.y > size.y - EDGE_MARGIN: direction.y = 1
	return direction

func _process(delta: float) -> void:
	var move_vec := Vector2.ZERO
	if Input.is_action_pressed("cam_left"):
		move_vec.x -= 1.0
	if Input.is_action_pressed("cam_right"):
		move_vec.x += 1.0
	if Input.is_action_pressed("cam_up"):
		move_vec.y -= 1.0
	if Input.is_action_pressed("cam_down"):
		move_vec.y += 1.0

	if edge_scroll_enabled and not _middle_dragging and not _right_down and DisplayServer.window_is_focused():
		move_vec += edge_direction(get_viewport().get_mouse_position(), get_viewport_rect().size)

	if move_vec != Vector2.ZERO:
		position += move_vec.normalized() * PAN_SPEED / zoom * (delta / Engine.time_scale)
		_clamp_position()

	if _shake_strength > 0.1:
		offset = Vector2(randf_range(-_shake_strength, _shake_strength), randf_range(-_shake_strength, _shake_strength))
		_shake_strength = lerpf(_shake_strength, 0.0, minf(1.0, delta * 8.0))
	else:
		_shake_strength = 0.0
		offset = Vector2.ZERO

func _clamp_position() -> void:
	var vp_size: Vector2 = get_viewport_rect().size / zoom
	var extra_right: float = SIDEBAR_WIDTH / zoom.x
	var min_x: float = vp_size.x * 0.5
	var max_x: float = world_bounds.x + extra_right - vp_size.x * 0.5
	var min_y: float = vp_size.y * 0.5
	var max_y: float = world_bounds.y - vp_size.y * 0.5
	if max_x < min_x:
		position.x = (world_bounds.x + extra_right) * 0.5
	else:
		position.x = clampf(position.x, min_x, max_x)
	if max_y < min_y:
		position.y = world_bounds.y * 0.5
	else:
		position.y = clampf(position.y, min_y, max_y)
