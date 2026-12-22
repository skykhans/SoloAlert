class_name RTSCamera
extends Camera2D

const DEPTH := 0.72
const FIELD_ZOOM := Vector2(1.0, DEPTH) * 1.2
const PAN_SPEED: float = 820.0
const EDGE_MARGIN := 48.0
const EDGE_SPEED := 1120.0
const SIDEBAR_DWELL := 0.14
const FOLLOW_FRACTION := 0.30
const SIDEBAR_WIDTH: float = 304.0
const SHAKE_DURATION := 0.24

var world_bounds: Vector2 = Vector2.ONE * GameData.MAP_WIDTH * GameData.TILE_SIZE
var edge_scroll_enabled: bool = true
var _edge_velocity := Vector2.ZERO
var _sidebar_hover := 0.0
var _middle_dragging: bool = false
var _right_down := false
var _right_dragging := false
var _right_origin := Vector2.ZERO
var _shake_strength: float = 0.0
var _shake_time := 0.0
var _follow_offset := Vector2.ZERO
var _follow_min := Vector2.ZERO
var _follow_max := Vector2.ZERO
var tracking: Array[Unit] = []
var _glide_target := Vector2.INF

func _ready() -> void:
	make_current()
	position_smoothing_enabled = false

func configure_bounds(size: Vector2) -> void:
	_reset_edge()
	world_bounds = size
	zoom = FIELD_ZOOM
	tracking.clear()
	_glide_target = Vector2.INF
	_middle_dragging = false
	_right_down = false
	_shake_strength = 0.0
	_shake_time = 0.0
	offset = Vector2.ZERO
	position = _bounded(position)

func toggle_tracking(squad: Array[Unit]) -> void:
	_reset_edge()
	if tracking == squad:
		tracking.clear()
	else:
		tracking = squad
		_glide_target = Vector2.INF

func jump_to(world_pos: Vector2) -> void:
	_reset_edge()
	tracking.clear()
	_glide_target = Vector2.INF
	position = _bounded(world_pos)
	force_update_scroll()

func glide_to(world_pos: Vector2) -> void:
	_reset_edge()
	tracking.clear()
	_glide_target = _bounded(world_pos)

func add_shake(amount: float) -> void:
	# Overlapping hits share one pulse, even when a salvo lands over several frames.
	_shake_strength = maxf(_shake_strength, amount)

func handle_camera_input(event: InputEvent, forming := false) -> bool:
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
		if not (forming and _right_down): jump_to(position - movement / zoom)
	return false

func _notification(what: int) -> void:
	if what in [NOTIFICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_reset_edge()
		_middle_dragging = false
		_right_down = false
		_right_dragging = false

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_MIDDLE and not mb.pressed:
			_middle_dragging = false

func track_movement(origin: Vector2, dest: Vector2) -> void:
	if not edge_scroll_enabled or not tracking.is_empty(): return
	var size := get_viewport_rect().size
	var field := size - Vector2(SIDEBAR_WIDTH, 0)
	var pixel := (origin - position) * zoom + size * 0.5
	if not Rect2(Vector2.ZERO, field).has_point(pixel): return
	var movement := dest - origin
	pixel += movement * zoom
	var margin := field * FOLLOW_FRACTION
	var outwards := pixel - pixel.clamp(margin, field - margin)
	# Balance opposite flanks before moving the camera, independent of unit processing order.
	if movement.x * outwards.x <= 0: outwards.x = 0
	if movement.y * outwards.y <= 0: outwards.y = 0
	_follow_min = _follow_min.min(outwards)
	_follow_max = _follow_max.max(outwards)

static func _edge_rate(distance: float) -> float:
	return 1.0 - smoothstep(2.0, EDGE_MARGIN, distance)

static func edge_direction(pixel: Vector2, size: Vector2) -> Vector2:
	if pixel.x < 0 or pixel.y < 0 or pixel.x > size.x or pixel.y > size.y: return Vector2.ZERO
	var direction := Vector2.ZERO
	var field_right := size.x - SIDEBAR_WIDTH
	var right := field_right if pixel.x <= field_right else size.x
	direction.x = _edge_rate(right - pixel.x) - _edge_rate(pixel.x)
	direction.y = _edge_rate(size.y - pixel.y) - _edge_rate(pixel.y)
	return direction

func scroll_at(pixel: Vector2) -> Vector2:
	if not edge_scroll_enabled or _middle_dragging or _right_down: return Vector2.ZERO
	var direction := edge_direction(pixel, get_viewport_rect().size)
	if direction == Vector2.ZERO: return direction
	var next := _bounded(position + direction.sign())
	if next.x == position.x: direction.x = 0
	if next.y == position.y: direction.y = 0
	return direction

func _reset_edge() -> void:
	_edge_velocity = Vector2.ZERO
	_sidebar_hover = 0.0
	_follow_offset = Vector2.ZERO
	_follow_min = Vector2.ZERO
	_follow_max = Vector2.ZERO

func _edge_input(pixel: Vector2, seconds: float) -> Vector2:
	var size := get_viewport_rect().size
	if not edge_scroll_enabled or _middle_dragging or _right_down or pixel != pixel.clamp(Vector2.ZERO, size):
		_reset_edge()
		return Vector2.ZERO
	var edge := scroll_at(pixel)
	# Crossing into the build panel should not nudge the battlefield.
	if edge.x > 0.0 and pixel.x <= size.x - SIDEBAR_WIDTH:
		_sidebar_hover += seconds
		if _sidebar_hover < SIDEBAR_DWELL: edge.x = 0.0
	else:
		_sidebar_hover = 0.0
	return edge

func _process(delta: float) -> void:
	var move_vec := Input.get_vector("cam_left", "cam_right", "cam_up", "cam_down")
	var seconds := delta / Engine.time_scale
	var edge := _edge_input(get_viewport().get_mouse_position(), seconds) if DisplayServer.window_is_focused() else Vector2.ZERO
	_pan(move_vec, seconds, edge)

	if _shake_strength <= 0.0: return
	_shake_time += seconds
	var scale_factor := float(Profile.option("shake_scale", 1.0))
	if _shake_time >= SHAKE_DURATION or scale_factor == 0.0:
		_shake_strength = 0.0
		_shake_time = 0.0
		offset = Vector2.ZERO
	else:
		var t := _shake_time / SHAKE_DURATION
		var pixels := _shake_strength * 0.4 * scale_factor * sin(TAU * t) * (1.0 - t)
		offset = Vector2.DOWN * pixels / zoom

func _pan(direction: Vector2, seconds: float, edge := Vector2.ZERO) -> void:
	if _follow_min != Vector2.ZERO or _follow_max != Vector2.ZERO:
		_follow_offset = _follow_min + _follow_max
		_follow_min = Vector2.ZERO
		_follow_max = Vector2.ZERO
	var speed := float(Profile.option("pan_speed", 1.0))
	var pan := direction.limit_length() * PAN_SPEED * seconds * speed
	if direction != Vector2.ZERO:
		_reset_edge()
	elif edge != Vector2.ZERO or _edge_velocity != Vector2.ZERO:
		var target := edge.limit_length() * EDGE_SPEED * speed
		var response := 36.0 if target.length_squared() < _edge_velocity.length_squared() else 13.0
		# Integrate the velocity curve over this frame for consistent travel at any FPS.
		var change := (target - _edge_velocity) * (1.0 - exp(-response * seconds))
		pan = target * seconds - change / response
		_edge_velocity += change
		if target == Vector2.ZERO and _edge_velocity.length_squared() < 1.0:
			_edge_velocity = Vector2.ZERO
	if pan != Vector2.ZERO:
		tracking.clear()
	elif not tracking.is_empty():
		var center := Vector2.ZERO
		for i in range(tracking.size() - 1, -1, -1):
			var member := tracking[i]
			if not is_instance_valid(member) or not member.is_alive or member.team != 0:
				tracking.remove_at(i)
			else:
				center += member.selection_position()
		if not tracking.is_empty():
			center = center / tracking.size() + Vector2.RIGHT * SIDEBAR_WIDTH * 0.5 / zoom.x
			position = _bounded(position.lerp(center, 1.0 - exp(-seconds * 8.0)))
			force_update_scroll()
		return
	if pan == Vector2.ZERO and _glide_target != Vector2.INF:
		var remaining := _glide_target - position
		if remaining.length_squared() < 9.0:
			jump_to(_glide_target)
		else:
			position = _bounded(position + remaining * (1.0 - exp(-seconds * 12.0)))
			force_update_scroll()
		return
	if pan == Vector2.ZERO and edge_scroll_enabled and not _middle_dragging and not _right_down and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		# Keep the remaining distance between physics ticks and ease to rest on arrival.
		pan = (_follow_offset * (1.0 - exp(-seconds * 7.0))).limit_length(PAN_SPEED * seconds)
		_follow_offset -= pan
		if _follow_offset.length_squared() < 0.25: _follow_offset = Vector2.ZERO
	else:
		_follow_offset = Vector2.ZERO
	if pan != Vector2.ZERO:
		_glide_target = Vector2.INF
		var next := position + pan / zoom
		position = _bounded(next)
		if position.x != next.x: _edge_velocity.x = 0.0
		if position.y != next.y: _edge_velocity.y = 0.0
		force_update_scroll()

func _bounded(point: Vector2) -> Vector2:
	var extent := world_bounds + Vector2(SIDEBAR_WIDTH / zoom.x, 0)
	var half := (get_viewport_rect().size / zoom).min(extent) * 0.5
	return point.clamp(half, extent - half)

# Rotate the artwork in screen space before undoing the camera's depth scale.
static func sprite_transform(pos: Vector2, angle: float) -> Transform2D:
	return Transform2D(angle, Vector2.ZERO).scaled(Vector2(1, 1.0 / DEPTH)).translated(pos)
