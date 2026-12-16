class_name RTSCamera
extends Camera2D
## Smooth RTS camera supporting Arrow panning, middle-drag, edge scroll, zoom, and screen shake.

const MIN_ZOOM: float = 0.55
const MAX_ZOOM: float = 1.75
const PAN_SPEED: float = 820.0
const EDGE_MARGIN: float = 14.0
const SIDEBAR_WIDTH: float = 304.0

var world_bounds: Vector2 = Vector2(2688.0, 2688.0)
var edge_scroll_enabled: bool = true
var target_zoom: float = 1.0
var _middle_dragging: bool = false
var _shake_strength: float = 0.0

func _ready() -> void:
	make_current()
	position_smoothing_enabled = false

func configure_bounds(size: Vector2) -> void:
	world_bounds = size
	_clamp_position()

func jump_to(world_pos: Vector2) -> void:
	position = world_pos
	_clamp_position()

func add_shake(amount: float) -> void:
	_shake_strength = minf(24.0, _shake_strength + amount)

func handle_camera_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_MIDDLE:
			_middle_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom_at_cursor(1.12)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_at_cursor(1.0 / 1.12)
	elif event is InputEventMouseMotion and _middle_dragging:
		var mm := event as InputEventMouseMotion
		position -= mm.relative / zoom
		_clamp_position()

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_MIDDLE and not mb.pressed:
			_middle_dragging = false

func _zoom_at_cursor(factor: float) -> void:
	var old_zoom: float = zoom.x
	var new_zoom: float = clampf(target_zoom * factor, MIN_ZOOM, MAX_ZOOM)
	target_zoom = new_zoom
	var mouse_world_before: Vector2 = get_global_mouse_position()
	zoom = Vector2(new_zoom, new_zoom)
	var mouse_world_after: Vector2 = get_global_mouse_position()
	position += (mouse_world_before - mouse_world_after)
	if not is_equal_approx(old_zoom, new_zoom):
		_clamp_position()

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

	if edge_scroll_enabled and not _middle_dragging and DisplayServer.window_is_focused():
		var vp: Rect2 = get_viewport_rect()
		var mp: Vector2 = get_viewport().get_mouse_position()
		if mp.x >= 0.0 and mp.x <= vp.size.x and mp.y >= 0.0 and mp.y <= vp.size.y:
			if mp.x < EDGE_MARGIN:
				move_vec.x -= 1.0
			elif mp.x > vp.size.x - EDGE_MARGIN and mp.x < vp.size.x - 1.0:
				move_vec.x += 1.0
			if mp.y < EDGE_MARGIN:
				move_vec.y -= 1.0
			elif mp.y > vp.size.y - EDGE_MARGIN:
				move_vec.y += 1.0

	if move_vec != Vector2.ZERO:
		position += move_vec.normalized() * (PAN_SPEED / zoom.x) * delta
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
		position.x = world_bounds.x * 0.5
	else:
		position.x = clampf(position.x, min_x, max_x)
	if max_y < min_y:
		position.y = world_bounds.y * 0.5
	else:
		position.y = clampf(position.y, min_y, max_y)
