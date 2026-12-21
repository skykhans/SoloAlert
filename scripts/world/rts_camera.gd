class_name RTSCamera
extends Camera2D
## Fixed-scale battlefield camera with manual panning and edge scrolling.

const DEPTH := 0.72
const FIELD_ZOOM := Vector2(1.32, 1.32 * DEPTH)
const PAN_SPEED: float = 820.0
const EDGE_MARGIN: float = 14.0
const FOLLOW_MARGIN := Vector2(180, 140)
const SIDEBAR_WIDTH: float = 304.0

var world_bounds: Vector2 = Vector2.ONE * GameData.MAP_WIDTH * GameData.TILE_SIZE
var edge_scroll_enabled: bool = true
var _middle_dragging: bool = false
var _right_down := false
var _right_dragging := false
var _right_origin := Vector2.ZERO
var _shake_strength: float = 0.0
var _follow_offset := Vector2.ZERO

func _ready() -> void:
	make_current()
	position_smoothing_enabled = false

func configure_bounds(size: Vector2) -> void:
	world_bounds = size
	zoom = FIELD_ZOOM
	_follow_offset = Vector2.ZERO
	_middle_dragging = false
	_right_down = false
	_shake_strength = 0.0
	offset = Vector2.ZERO
	_clamp_position()

func jump_to(world_pos: Vector2) -> void:
	_follow_offset = Vector2.ZERO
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

func track_movement(origin: Vector2, dest: Vector2) -> void:
	if not edge_scroll_enabled: return
	var size := get_viewport_rect().size
	var field := size - Vector2(SIDEBAR_WIDTH, 0)
	var pixel := (origin - position) * zoom + size * 0.5
	if not Rect2(Vector2.ZERO, field).has_point(pixel): return
	var movement := dest - origin
	pixel += movement * zoom
	var outwards := pixel - pixel.clamp(FOLLOW_MARGIN, field - FOLLOW_MARGIN)
	# Use the leading unit on each axis, so larger groups don't scroll faster.
	if movement.x * outwards.x > 0 and absf(outwards.x) > absf(_follow_offset.x):
		_follow_offset.x = outwards.x
	if movement.y * outwards.y > 0 and absf(outwards.y) > absf(_follow_offset.y):
		_follow_offset.y = outwards.y

static func edge_direction(pixel: Vector2, size: Vector2) -> Vector2:
	if pixel.x < 0 or pixel.y < 0 or pixel.x > size.x or pixel.y > size.y: return Vector2.ZERO
	var direction := Vector2.ZERO
	var field_right := size.x - SIDEBAR_WIDTH
	var right := field_right if pixel.x <= field_right else size.x
	direction.x = smoothstep(1.0, EDGE_MARGIN, pixel.x) - smoothstep(1.0, EDGE_MARGIN, right - pixel.x)
	direction.y = smoothstep(1.0, EDGE_MARGIN, pixel.y) - smoothstep(1.0, EDGE_MARGIN, size.y - pixel.y)
	return direction

func _process(delta: float) -> void:
	var move_vec := Input.get_vector("cam_left", "cam_right", "cam_up", "cam_down")
	if edge_scroll_enabled and not _middle_dragging and not _right_down and DisplayServer.window_is_focused():
		move_vec += edge_direction(get_viewport().get_mouse_position(), get_viewport_rect().size)
	_pan(move_vec, delta / Engine.time_scale)

	if _shake_strength > 0.1:
		offset = Vector2(randf_range(-_shake_strength, _shake_strength), randf_range(-_shake_strength, _shake_strength))
		_shake_strength = lerpf(_shake_strength, 0.0, minf(1.0, delta * 8.0))
	else:
		_shake_strength = 0.0
		offset = Vector2.ZERO

func _pan(direction: Vector2, seconds: float) -> void:
	var pan := direction.limit_length() * PAN_SPEED * seconds
	if pan == Vector2.ZERO and not _middle_dragging and not _right_down and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		pan = (_follow_offset * (1.0 - exp(-seconds * 10.0))).limit_length(PAN_SPEED * seconds)
	_follow_offset = Vector2.ZERO
	if pan != Vector2.ZERO:
		jump_to(position + pan / zoom)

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
