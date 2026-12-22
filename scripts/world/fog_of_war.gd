class_name FogOfWar
extends Node2D
## Grid-based 3-state Fog of War (Unexplored / Shroud / Visible) with R8 shader overlay and span-cached reveal.

var side := GameData.MAP_WIDTH
const TS: int = GameData.TILE_SIZE
const INV_TS: float = 1.0 / float(TS)

enum Vis {
	UNEXPLORED = 0,
	SHROUD = 1,
	VISIBLE = 2,
}

static var _circle_spans: Dictionary = {} # radius -> PackedInt32Array of dx_max for dy in [-r..r]

var fog_enabled: bool = true
var state: PackedByteArray = PackedByteArray()
var version: int = 0
var _img: Image
var _tex: ImageTexture
var _sprite: Sprite2D
var _source_max_sight: PackedByteArray = PackedByteArray()
var _active_cells: PackedInt32Array = PackedInt32Array()
var _coverage_delta := PackedInt32Array()
var _prev_state: PackedByteArray = PackedByteArray()
var _vis_y0: int = 0
var _vis_y1: int = -1

func _ready() -> void:
	_sprite = Sprite2D.new()
	_sprite.centered = false
	_sprite.scale = Vector2(TS, TS)
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://art/shaders/fog.gdshader")
	_sprite.material = mat
	add_child(_sprite)
	_resize(side)

func _resize(new_side: int) -> void:
	side = new_side
	state.resize(side * side)
	state.fill(Vis.UNEXPLORED)
	_prev_state = state.duplicate()
	_vis_y0 = 0
	_vis_y1 = -1
	_coverage_delta.resize(side * (side + 1))
	_source_max_sight.resize(side * side)
	_source_max_sight.fill(0)

	_img = Image.create_from_data(side, side, false, Image.FORMAT_R8, state)
	_tex = ImageTexture.create_from_image(_img)
	_sprite.texture = _tex

static func _get_spans(radius: int) -> PackedInt32Array:
	if _circle_spans.has(radius):
		return _circle_spans[radius]
	var spans := PackedInt32Array()
	spans.resize(radius * 2 + 1)
	var r2 := radius * radius
	for i in range(radius * 2 + 1):
		var dy := i - radius
		spans[i] = int(sqrt(float(r2 - dy * dy)))
	_circle_spans[radius] = spans
	return spans

func set_fog_enabled(enabled: bool, new_side := side) -> void:
	if side != new_side: _resize(new_side)
	fog_enabled = enabled
	visible = enabled
	if not enabled:
		state.fill(Vis.VISIBLE)
		_vis_y0 = 0
		_vis_y1 = side - 1
		version += 1
	else:
		state.fill(Vis.UNEXPLORED)
		_vis_y0 = 0
		_vis_y1 = -1
		_sync_image(true)

func reset_fog() -> void:
	if fog_enabled:
		state.fill(Vis.UNEXPLORED)
		_vis_y0 = 0
		_vis_y1 = -1
		_sync_image(true)
	else:
		state.fill(Vis.VISIBLE)
		_vis_y0 = 0
		_vis_y1 = side - 1
		version += 1

func reveal_circle(center_cell: Vector2i, radius_tiles: int, visibility := Vis.VISIBLE) -> void:
	if not fog_enabled:
		return
	var spans := _get_spans(radius_tiles)
	var cx := center_cell.x
	var cy := center_cell.y
	var y0 := maxi(0, cy - radius_tiles)
	var y1 := mini(side - 1, cy + radius_tiles)
	if visibility == Vis.VISIBLE:
		if _vis_y1 < 0:
			_vis_y0 = y0
			_vis_y1 = y1
		else:
			if y0 < _vis_y0: _vis_y0 = y0
			if y1 > _vis_y1: _vis_y1 = y1
	for y in range(y0, y1 + 1):
		var dx_max: int = spans[y - cy + radius_tiles]
		var x0 := maxi(0, cx - dx_max)
		var x1 := mini(side - 1, cx + dx_max)
		var row := y * side
		for x in range(x0, x1 + 1):
			state[row + x] = visibility

func _begin_recompute(satellite: bool, jammers: Array) -> void:
	if satellite:
		state.fill(Vis.VISIBLE)
		_vis_y0 = 0
		_vis_y1 = side - 1
	else:
		if _vis_y1 >= _vis_y0:
			var i0 := _vis_y0 * side
			var i1 := (_vis_y1 + 1) * side
			for i in range(i0, i1):
				if state[i] == Vis.VISIBLE:
					state[i] = Vis.SHROUD
		_vis_y0 = 0
		_vis_y1 = -1
	for jammer in jammers:
		reveal_circle(jammer.cell, jammer.sight, Vis.UNEXPLORED)

func recompute(sources: Array, satellite := false, jammers: Array = []) -> void:
	if not fog_enabled:
		return
	_begin_recompute(satellite, jammers)
	if not satellite or not jammers.is_empty():
		_active_cells.clear()
		for src in sources:
			var c: Vector2i = src.cell
			if c.x < 0 or c.x >= side or c.y < 0 or c.y >= side:
				continue
			var idx := c.y * side + c.x
			var sight: int = src.sight
			if _source_max_sight[idx] == 0:
				_active_cells.append(idx)
				_source_max_sight[idx] = sight
			elif sight > _source_max_sight[idx]:
				_source_max_sight[idx] = sight
		_reveal_sources()
	_sync_image()

## Zero-Dictionary fast path scanning only player-allied teams.
func recompute_allied(world: Node, satellite: bool, jammers: Array) -> void:
	if not fog_enabled:
		return
	_begin_recompute(satellite, jammers)
	if not satellite or not jammers.is_empty():
		_active_cells.clear()
		var player_side: int = world.team_side(0)
		for t: int in world._buildings_by_team:
			if t != 0 and world.team_side(t) != player_side:
				continue
			for b: Building in world._buildings_by_team[t]:
				if b.is_alive:
					var cx := floori(b.position.x * INV_TS)
					var cy := floori(b.position.y * INV_TS)
					if cx >= 0 and cx < side and cy >= 0 and cy < side:
						var idx := cy * side + cx
						var sight: int = world.weather.sight(b, b.sight_range)
						if _source_max_sight[idx] == 0:
							_active_cells.append(idx)
							_source_max_sight[idx] = sight
						elif sight > _source_max_sight[idx]:
							_source_max_sight[idx] = sight
		for t: int in world._units_by_team:
			if t != 0 and world.team_side(t) != player_side:
				continue
			for u: Unit in world._units_by_team[t]:
				if u.is_alive:
					var cx := floori(u.position.x * INV_TS)
					var cy := floori(u.position.y * INV_TS)
					if cx >= 0 and cx < side and cy >= 0 and cy < side:
						var idx := cy * side + cx
						var sight := u.field_sight()
						if _source_max_sight[idx] == 0:
							_active_cells.append(idx)
							_source_max_sight[idx] = sight
						elif sight > _source_max_sight[idx]:
							_source_max_sight[idx] = sight
		_reveal_sources()
	_sync_image()

## Zero-Dictionary fast path used by BattleWorld._update_fog().
func recompute_from_entities(buildings: Array[Building], units: Array[Unit], world: Node, satellite: bool, jammers: Array) -> void:
	if buildings == world.buildings and units == world.units:
		recompute_allied(world, satellite, jammers)
		return
	if not fog_enabled:
		return
	_begin_recompute(satellite, jammers)
	if not satellite or not jammers.is_empty():
		_active_cells.clear()
		for b in buildings:
			if b.is_alive and world.allied(b.team, 0):
				var cx := floori(b.position.x * INV_TS)
				var cy := floori(b.position.y * INV_TS)
				if cx >= 0 and cx < side and cy >= 0 and cy < side:
					var idx := cy * side + cx
					var sight: int = world.weather.sight(b, b.sight_range)
					if _source_max_sight[idx] == 0:
						_active_cells.append(idx)
						_source_max_sight[idx] = sight
					elif sight > _source_max_sight[idx]:
						_source_max_sight[idx] = sight
		for u in units:
			if u.is_alive and world.allied(u.team, 0):
				var cx := floori(u.position.x * INV_TS)
				var cy := floori(u.position.y * INV_TS)
				if cx >= 0 and cx < side and cy >= 0 and cy < side:
					var idx := cy * side + cx
					var sight := u.field_sight()
					if _source_max_sight[idx] == 0:
						_active_cells.append(idx)
						_source_max_sight[idx] = sight
					elif sight > _source_max_sight[idx]:
						_source_max_sight[idx] = sight
		_reveal_sources()
	_sync_image()

func _reveal_sources() -> void:
	if _active_cells.size() < side:
		for idx in _active_cells:
			var sight: int = _source_max_sight[idx]
			_source_max_sight[idx] = 0
			reveal_circle(Vector2i(idx % side, idx / side), sight)
		return
	# Large formations overlap heavily. Count span starts and ends once per row.
	_coverage_delta.fill(0)
	for idx in _active_cells:
		var r := _source_max_sight[idx]
		_source_max_sight[idx] = 0
		var spans := _get_spans(r)
		var cx := idx % side
		var cy := idx / side
		for y in range(maxi(0, cy - r), mini(side, cy + r + 1)):
			var row := y * (side + 1)
			var dx := spans[y - cy + r]
			_coverage_delta[row + maxi(0, cx - dx)] += 1
			_coverage_delta[row + mini(side, cx + dx + 1)] -= 1
	for y in side:
		var coverage := 0
		var row := y * side
		var row_lit := false
		for i in range(row, row + side):
			coverage += _coverage_delta[i + y]
			if coverage > 0:
				state[i] = Vis.VISIBLE
				row_lit = true
		if row_lit:
			if _vis_y1 < 0:
				_vis_y0 = y
				_vis_y1 = y
			else:
				if y < _vis_y0: _vis_y0 = y
				if y > _vis_y1: _vis_y1 = y

func is_cell_visible(c: Vector2i) -> bool:
	if not fog_enabled:
		return true
	if c.x < 0 or c.x >= side or c.y < 0 or c.y >= side:
		return false
	return state[c.y * side + c.x] == Vis.VISIBLE

func is_cell_explored(c: Vector2i) -> bool:
	if not fog_enabled:
		return true
	if c.x < 0 or c.x >= side or c.y < 0 or c.y >= side:
		return false
	return state[c.y * side + c.x] != Vis.UNEXPLORED

func is_world_visible(pos: Vector2) -> bool:
	if not fog_enabled:
		return true
	var cx := floori(pos.x * INV_TS)
	var cy := floori(pos.y * INV_TS)
	if cx < 0 or cx >= side or cy < 0 or cy >= side:
		return false
	return state[cy * side + cx] == Vis.VISIBLE

func get_cell_vis(x: int, y: int) -> int:
	if not fog_enabled:
		return Vis.VISIBLE
	if x < 0 or x >= side or y < 0 or y >= side:
		return Vis.UNEXPLORED
	return state[y * side + x]

func _sync_image(force := false) -> void:
	if not force and state == _prev_state:
		return
	_prev_state = state.duplicate()
	version += 1
	_img.set_data(side, side, false, Image.FORMAT_R8, state)
	_tex.update(_img)
