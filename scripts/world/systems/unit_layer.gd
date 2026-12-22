extends Node2D
## Ground models retain their Y sort. Aircraft with independent altitude share a draw per texture.

var world: BattleWorld
var field := preload("res://scripts/world/systems/field_light.gd").new()
var _air := Node2D.new()
var _nearby: Array[Unit] = []
var _air_groups := {}
var _meshes := {}
var _occupied := {}
var _group_labels := {}
var _groups_dirty := true
var _quad := QuadMesh.new()

func _ready() -> void:
	field.world = world
	field.hide()
	add_child(field)
	_quad.size = Vector2.ONE
	_air.material = SpriteAtlas.detail_material.duplicate()
	_air.material.set_shader_parameter("instanced", true)
	_air.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_air.show_behind_parent = true
	add_child(_air)
	_air.draw.connect(_draw_air)

func reset() -> void:
	_meshes.clear()
	_air_groups.clear()
	_nearby.clear()
	_group_labels.clear()
	_groups_dirty = true
	field.reset()
	queue_redraw()
	_air.queue_redraw()

func mark_groups_dirty() -> void:
	_groups_dirty = true

func refresh() -> void:
	world.spatial.query_rect(world.animation_bounds, _nearby)
	field.refresh()
	queue_redraw()
	_air.queue_redraw()

func _draw_air() -> void:
	for texture in _air_groups:
		(_air_groups[texture] as Array).clear()
	var bounds := world.animation_bounds
	for unit in _nearby:
		if not is_instance_valid(unit) or not unit.is_air or not unit.is_batched_aircraft() or not unit.visible or not unit.is_alive: continue
		if not bounds.has_point(unit.position): continue
		var texture := unit._hull_sprite.texture
		var bucket: Array
		if _air_groups.has(texture):
			bucket = _air_groups[texture]
		else:
			bucket = []
			_air_groups[texture] = bucket
		bucket.append(unit)
	for texture in _air_groups:
		var group: Array = _air_groups[texture]
		if group.is_empty(): continue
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

# Derive labels from the same membership used by recall, reinforcement and saves.
func group_labels() -> Dictionary:
	if _groups_dirty:
		_groups_dirty = false
		_group_labels.clear()
		for number in 10:
			if not world.control_groups.has(number): continue
			var digit := str(number)
			for member in world.control_groups[number]:
				if member is Unit and member.team == GameData.Team.PLAYER and member.is_alive:
					_group_labels[member] = _group_labels[member] + "·" + digit if _group_labels.has(member) else digit
	return _group_labels

# Reserve the team stripe on the left and the group badge on the right.
func reserve(point: Vector2, width: float, veteran: bool, badge := 0.0, rows := 8) -> Vector2:
	var x0 := floori((point.x - width * 0.5 - 4.0) / 4.0)
	var x1 := floori((point.x + width * 0.5 + 1.0 + badge) / 4.0)
	var start := roundi(point.y / 8.0)
	for step in 2 * rows + 1:
		var row := start + (step / 2 if step % 2 == 0 else -(step + 1) / 2)
		var first := row - (3 if veteran or badge > 0 else 0)
		var free := true
		for y in range(first, row + 1):
			var row_bits: int = (y + 0x80000) << 21
			for x in range(x0, x1 + 1):
				if _occupied.has(row_bits | ((x + 0x80000) & 0x1FFFFF)):
					free = false
					break
			if not free: break
		if not free: continue
		for y in range(first, row + 1):
			var row_bits: int = (y + 0x80000) << 21
			for x in range(x0, x1 + 1): _occupied[row_bits | ((x + 0x80000) & 0x1FFFFF)] = true
		return Vector2(point.x, row * 8.0)
	return Vector2.INF

func _draw() -> void:
	_occupied.clear()
	var groups := group_labels()
	var ordinary: Array[Unit] = []
	for unit in _nearby:
		if not is_instance_valid(unit) or not unit.visible or not unit.is_alive or not world.animation_bounds.has_point(unit.position): continue
		var priority := unit.selected or world.tactical_overlay.marked_enemies.has(unit)
		if not priority and not groups.has(unit) and not unit.needs_health_bar(): continue
		if unit._side != unit._player_side and not world.spotted(unit, 0): continue
		if unit._is_naval and not unit._is_submerged and unit.get_hp_ratio() < 0.58:
			var hole := Unit.UnitVisuals.damage_point(unit)
			var axis := Vector2.from_angle(unit._hull_angle)
			var span := axis * (unit._visual_width * 0.065)
			draw_line(hole - span, hole + span, Color("251d18df"), 7)
			draw_line(hole - span, hole + span, Color("110e0c"), 3)
			if unit.get_hp_ratio() < 0.3:
				ProjectileFX.FXRenderer.draw_frame(self, hole, 34, 25 + int(world.elapsed_time * 14) % 9, 0.9)
		elif unit.impact_mark != Vector2.INF and unit.hp < unit.max_hp and not unit.cloaked:
			var dent := unit.position + unit._hull_sprite.position + unit.impact_mark.rotated(unit._hull_angle) - Vector2(0, unit._sprite_lift)
			draw_circle(dent + Vector2.DOWN, 2.1, Color("fdc893ad"))
			draw_circle(dent, 1.9, Color("100d0cde"))
		if unit.get_hp_ratio() < 0.32 and not unit.is_infantry and not unit._is_fleet and not unit.is_air and not unit.cloaked:
			_draw_breach(unit)
		if priority: _health(unit, true, groups.get(unit, ""))
		else: ordinary.append(unit)
	for unit in ordinary: _health(unit, false, groups.get(unit, ""))

func _draw_breach(unit: Unit) -> void:
	var point := Unit.UnitVisuals.damage_point(unit)
	draw_set_transform(point, unit._hull_angle, Vector2.ONE * unit._visual_width / 46.0)
	draw_texture_rect(SpriteAtlas.ground_shadow,Rect2(-13,-11,26,22),false,Color("170f0bdc"))
	var edge := PackedVector2Array([Vector2(-7,-3),Vector2(-3,-6),Vector2(0,-3),Vector2(5,-4),Vector2(3,1),Vector2(6,4),Vector2(-5,3)])
	draw_polyline(edge,Color("a3866b"),2)
	draw_colored_polygon(edge,Color("1b1716"))
	draw_line(Vector2(-7,4),Vector2(-11,9),Color("332921"),3)
	draw_line(Vector2(-7,3),Vector2(-11,8),Color("b4aba1"),1)
	if unit.get_hp_ratio() < 0.18:
		draw_line(Vector2(-3,-2),Vector2(2,1),Color("ff8838",0.68 + 0.3 * sin(world.elapsed_time * 13)),1.8)
	draw_set_transform(Vector2.ZERO)

static func bar_width(unit: Unit, priority: bool) -> float:
	var size := unit._visual_width * (0.85 if unit.is_infantry else 1.0)
	return roundf(clampf(size * 0.64, 16, 64) if priority else clampf(size * 0.46, 12, 42))

func _health(unit: Unit, priority: bool, group: String) -> void:
	var bounds := unit.get_selection_rect()
	var show_bar := priority or unit.needs_health_bar()
	var width := bar_width(unit, priority) if show_bar else 7.0
	var span := maxf(width, unit.rank_width()) if unit.vet_rank > 0 else width
	var anchor := Vector2(bounds.get_center().x, bounds.position.y - 10.0)
	var badge := 0.0
	if not group.is_empty(): badge = UITheme.FONT.get_string_size(group, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 9
	# Keep secondary bars near their own unit in a crowd.
	var rows := 8 if priority or badge > 0 else (4 if unit.vet_rank > 0 else 2)
	var slot := reserve(anchor, span, unit.vet_rank > 0, (badge + 3) / world.camera.zoom.x if badge else 0.0, rows)
	if slot == Vector2.INF: return
	if absf(slot.y - anchor.y) > 5.0: draw_line(anchor, slot, Color(unit.get_team_color(), 0.65))
	if show_bar: unit.draw_health(self, slot, width, priority)
	if group.is_empty(): return
	var corner := slot + Vector2(span * 0.5 + 2, 5)
	draw_set_transform(corner, 0, Vector2.ONE / world.camera.zoom)
	var plate := Rect2(0, -18, badge, 18)
	draw_rect(plate, Color("101820f5"))
	draw_rect(plate, Color("c5ac78"), false, 1.0)
	draw_string(UITheme.FONT, Vector2(0, -4), group, HORIZONTAL_ALIGNMENT_CENTER, badge, 14, Color("ffdf94"))
	draw_set_transform(Vector2.ZERO)
