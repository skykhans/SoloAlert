extends Node2D
## Both directions share a mechanical sequence. Only the destination owns the animation.

const UNFOLD := 1.65
const PACK := 1.30
var progress: float
var _unfolding: bool
var _site: Vector2
var _truck_offset: Vector2
var _truck: Texture2D
var _frame: Rect2
var _truck_rect: Rect2
var _flip: bool
var _yard: Texture2D
var _size: Vector2
var _foundation: Color

func _init(yard: Building, truck: Unit, unfolding: bool) -> void:
	name = "BaseTransition"
	_unfolding = unfolding
	_site = yard.position
	_size = yard._visual_size
	_yard = yard._sprite.texture
	_foundation = GameData.WorldDefs.LANDSCAPES[yard.world_ref.battle_map.map_id][1]
	var hull := truck._hull_sprite
	_truck = hull.texture
	_frame = Rect2(Vector2(hull.frame_coords) * hull.get_rect().size, hull.get_rect().size)
	_flip = hull.flip_h
	var scale_factor := Vector2(1, 1.0 / RTSCamera.DEPTH) * truck._hull_scale
	_truck_rect = Rect2(hull.get_rect().position * scale_factor, hull.get_rect().size * scale_factor)
	_truck_offset = truck.position - _site
	var source: EntityBase = truck if unfolding else yard
	var previous := source.get_node_or_null("BaseTransition")
	progress = 0.0 if unfolding else 1.0
	if previous and not previous.is_queued_for_deletion():
		progress = previous.progress
		_frame = previous._frame
		_flip = previous._flip
		if not unfolding: _truck_offset = previous._truck_offset
	source.hide()
	yard._sprite.hide()
	yard.machinery.hide()
	hull.hide()
	modulate = hull.modulate

func _process(delta: float) -> void:
	var host := get_parent() as EntityBase
	position = _site - host.position
	var goal := 1.0 if _unfolding else 0.0
	progress = move_toward(progress, goal, delta / (UNFOLD if _unfolding else PACK))
	# An immediate move drives the truck out of the collapsing yard.
	if not _unfolding: progress = minf(progress, 1.0 - smoothstep(0, 42, position.length()))
	if progress == goal:
		if _unfolding:
			host._sprite.show()
			host.machinery.show()
		else:
			host._hull_sprite.show()
		host.queue_redraw()
		hide()
		queue_free()
	else:
		queue_redraw()

func _draw() -> void:
	var half := _size.x * 0.5
	var foot := Vector2(0, half * 0.38)
	var legs := smoothstep(0.04, 0.34, progress)
	var base := smoothstep(0.15, 0.48, progress)
	var lift := smoothstep(0.22, 0.77, progress)
	var crane := smoothstep(0.68, 1.0, progress)
	var extent := Vector2(1.58, 1.1) * half
	draw_texture_rect(SpriteAtlas.foundation, Rect2(foot - extent, extent * 2), false, Color(_foundation, 0.85 * legs))
	extent = Vector2(1.28, 0.76) * half
	draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(foot - extent, extent * 2), false, Color(0.04, 0.07, 0.10, 0.62 * base))
	var extension := legs * (1.0 - smoothstep(0.44, 0.67, progress))
	if extension > 0:
		for side in [-1, 1]:
			for depth in [-1, 1]:
				var pivot := Vector2(side * 7, depth * 4 + 12)
				var pad := pivot + Vector2(side * 25, depth * 14) * extension
				draw_line(pivot, pad, Color("222a30"), 5, true)
				draw_line(pivot, pad, Color("c8b27a"), 2, true)
				draw_rect(Rect2(pad - Vector2(4, 3), Vector2(8, 6)), Color("242933"))
				draw_line(pad + Vector2(-3, -2), pad + Vector2(3, -2), Color("e8a832"), 2)
	if base < 1:
		var center := _truck_offset * (1.0 - legs) - position
		if not _unfolding:
			var hull: Sprite2D = get_parent()._hull_sprite
			_frame.position = Vector2(hull.frame_coords) * _frame.size
			_flip = hull.flip_h
			center -= _truck_offset * (1.0 - smoothstep(0, 0.2, progress))
		draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(center - Vector2(24, 14), Vector2(48, 30)), false, Color(0.04, 0.06, 0.09, 0.68 * (1.0 - base)))
		draw_set_transform(center + Vector2.DOWN * (base * 8 - legs * 3), 0, Vector2(-1 if _flip else 1, 1))
		draw_texture_rect_region(_truck, _truck_rect, _frame, Color(Color.WHITE, 1.0 - smoothstep(0.28, 0.48, progress)))
		draw_set_transform(Vector2.ZERO)
	if base <= 0: return
	# Lock the chassis to the ground, then raise the workshop and finally the crane.
	draw_set_transform(Vector2(-half, half - _size.y), 0, _size / 100.0)
	_section(70, 30, 70, base)
	_section(24, 46 * lift, 70 - 46 * lift, base)
	_section(0, 24 * crane, 24 - 24 * crane, crane)
	if lift > 0.05 and lift < 0.95:
		Building.Visuals.weld(self, Vector2(50 + 30 * sin(progress * 22), 70 - 38 * lift), progress * UNFOLD)

func _section(top: float, height: float, y: float, alpha: float) -> void:
	if height <= 0: return
	var src := Rect2(0, top, 100, height)
	draw_texture_rect_region(_yard, Rect2(0, y, 100, height), Rect2(src.position * _yard.get_size() / 100, src.size * _yard.get_size() / 100), Color(Color.WHITE, alpha))
