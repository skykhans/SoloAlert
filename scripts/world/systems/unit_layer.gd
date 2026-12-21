extends Node2D
## Ground models retain their Y sort. Aircraft with independent altitude share a draw per texture.

var world: BattleWorld
var _air := Node2D.new()
var _nearby: Array[Unit] = []
var _meshes := {}
var _occupied := {}
var _quad := QuadMesh.new()

func _ready() -> void:
	_quad.size = Vector2.ONE
	_air.material = SpriteAtlas.detail_material.duplicate()
	_air.material.set_shader_parameter("instanced", true)
	_air.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_air.show_behind_parent = true
	add_child(_air)
	_air.draw.connect(_draw_air)

func reset() -> void:
	_meshes.clear()
	refresh()

func refresh() -> void:
	var bounds := world.animation_bounds
	_nearby = world.spatial.nearby_units(bounds.get_center(), bounds.size[bounds.size.max_axis_index()] * 0.5)
	queue_redraw()
	_air.queue_redraw()

func _draw_air() -> void:
	var groups := {}
	for unit in _nearby:
		if not is_instance_valid(unit) or not unit.is_air or not unit.is_batched_aircraft() or not unit.visible or not unit.is_alive: continue
		if not world.animation_bounds.has_point(unit.position): continue
		var texture := unit._hull_sprite.texture
		if not groups.has(texture): groups[texture] = []
		groups[texture].append(unit)
	for texture in groups:
		var group: Array = groups[texture]
		if not _meshes.has(texture):
			var mesh := MultiMesh.new()
			mesh.transform_format = MultiMesh.TRANSFORM_2D
			mesh.use_custom_data = true
			mesh.use_colors = true
			mesh.mesh = _quad
			_meshes[texture] = mesh
		var batch: MultiMesh = _meshes[texture]
		if group.size() > batch.instance_count: batch.instance_count = nearest_po2(group.size())
		batch.visible_instance_count = group.size()
		for i in group.size():
			var unit: Unit = group[i]
			var sprite := unit._hull_sprite
			var scale_uv := Vector2.ONE / Vector2(sprite.hframes, sprite.vframes)
			var uv := Vector2(sprite.frame_coords) * scale_uv
			if sprite.flip_h:
				uv.x += scale_uv.x
				scale_uv.x *= -1.0
			var rect := sprite.get_rect()
			var pose := (unit.transform * sprite.transform).translated_local(rect.get_center()).scaled_local(Vector2(rect.size.x, -rect.size.y))
			batch.set_instance_transform_2d(i, pose)
			batch.set_instance_color(i, sprite.modulate * unit.modulate)
			batch.set_instance_custom_data(i, Color(uv.x, uv.y, scale_uv.x, scale_uv.y))
		_air.draw_multimesh(batch, texture)

# Each row reserves horizontal spans, including the team stripe and rank pips.
func reserve(point: Vector2, width: float, veteran: bool) -> Vector2:
	var x0 := floori((point.x - width * 0.5 - 4.0) / 8.0)
	var x1 := floori((point.x + width * 0.5 + 1.0) / 8.0)
	var start := roundi(point.y / 8.0)
	for step in 17:
		var row := start + (step / 2 if step % 2 == 0 else -(step + 1) / 2)
		var first := row - (2 if veteran else 0)
		var free := true
		for y in range(first, row + 1):
			for x in range(x0, x1 + 1):
				if _occupied.has(Vector2i(x, y)):
					free = false
					break
			if not free: break
		if not free: continue
		for y in range(first, row + 1):
			for x in range(x0, x1 + 1): _occupied[Vector2i(x, y)] = true
		return Vector2(point.x, row * 8.0)
	return Vector2.INF

func _draw() -> void:
	_occupied.clear()
	var ordinary: Array[Unit] = []
	for unit in _nearby:
		if not is_instance_valid(unit) or not unit.visible or not unit.is_alive or not world.animation_bounds.has_point(unit.position): continue
		var priority := unit.selected or world.tactical_overlay.marked_enemies.has(unit)
		if not priority and unit.vet_rank == 0 and unit.hp >= unit.max_hp * (0.75 if unit.is_air else 0.999): continue
		if unit._side != unit._player_side and not world.spotted(unit, 0): continue
		if unit.impact_mark != Vector2.INF and unit.hp < unit.max_hp and not unit.cloaked:
			var dent := unit.position + unit._hull_sprite.position + unit.impact_mark.rotated(unit._hull_angle) - Vector2(0, unit._sprite_lift)
			draw_circle(dent + Vector2.DOWN, 2.1, Color("fdc893ad"))
			draw_circle(dent, 1.9, Color("100d0cde"))
		if priority: _health(unit, true)
		else: ordinary.append(unit)
	for unit in ordinary: _health(unit, false)

func _health(unit: Unit, priority: bool) -> void:
	var bounds := unit.get_selection_rect()
	var width := unit._visual_width * 0.72 if unit._is_fleet else bounds.size.x
	width = maxf(20.0, width) if priority else clampf(width, 13.0, 18.0)
	var anchor := Vector2(bounds.get_center().x, bounds.position.y - 8.0)
	var slot := reserve(anchor, width, unit.vet_rank > 0)
	if slot == Vector2.INF: return
	if absf(slot.y - anchor.y) > 5.0: draw_line(anchor, slot, Color(unit.get_team_color(), 0.65))
	unit.draw_health(self, slot, width, priority)
