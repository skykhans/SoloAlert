class_name FogOfWar
extends Node2D
## Grid-based 3-state Fog of War (Unexplored / Shroud / Visible) with smooth bilinear overlay.

const W: int = GameData.MAP_WIDTH
const H: int = GameData.MAP_HEIGHT
const TS: int = GameData.TILE_SIZE

enum Vis {
	UNEXPLORED = 0,
	SHROUD = 1,
	VISIBLE = 2,
}

var fog_enabled: bool = true
var state: PackedByteArray = PackedByteArray()
var _img: Image
var _tex: ImageTexture
var _sprite: Sprite2D

func _ready() -> void:
	state.resize(W * H)
	state.fill(Vis.UNEXPLORED)
	_img = Image.create(W, H, false, Image.FORMAT_RGBA8)
	_img.fill(Color(0.02, 0.03, 0.05, 0.96))
	_tex = ImageTexture.create_from_image(_img)

	_sprite = Sprite2D.new()
	_sprite.centered = false
	_sprite.texture = _tex
	_sprite.scale = Vector2(TS, TS)
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	add_child(_sprite)

func set_fog_enabled(enabled: bool) -> void:
	fog_enabled = enabled
	visible = enabled
	if not enabled:
		state.fill(Vis.VISIBLE)
	else:
		state.fill(Vis.UNEXPLORED)
		_sync_image()

func reset_fog() -> void:
	if fog_enabled:
		state.fill(Vis.UNEXPLORED)
		_sync_image()
	else:
		state.fill(Vis.VISIBLE)

func reveal_circle(center_cell: Vector2i, radius_tiles: int, visibility := Vis.VISIBLE) -> void:
	if not fog_enabled:
		return
	var r2: int = radius_tiles * radius_tiles
	var y0: int = maxi(0, center_cell.y - radius_tiles)
	var y1: int = mini(H - 1, center_cell.y + radius_tiles)
	var x0: int = maxi(0, center_cell.x - radius_tiles)
	var x1: int = mini(W - 1, center_cell.x + radius_tiles)
	for y in range(y0, y1 + 1):
		var dy: int = y - center_cell.y
		for x in range(x0, x1 + 1):
			var dx: int = x - center_cell.x
			if dx * dx + dy * dy <= r2:
				state[y * W + x] = visibility

func recompute(sources: Array, satellite := false, jammers: Array = []) -> void:
	if not fog_enabled:
		return
	if satellite:
		state.fill(Vis.VISIBLE)
	else:
		for i in range(W * H):
			if state[i] == Vis.VISIBLE: state[i] = Vis.SHROUD
	for jammer in jammers:
		reveal_circle(jammer.cell, jammer.sight, Vis.UNEXPLORED)
	if not satellite or not jammers.is_empty():
		for src in sources:
			reveal_circle(src.cell, src.sight)
	_sync_image()

func is_cell_visible(c: Vector2i) -> bool:
	if not fog_enabled:
		return true
	if c.x < 0 or c.x >= W or c.y < 0 or c.y >= H:
		return false
	return state[c.y * W + c.x] == Vis.VISIBLE

func is_cell_explored(c: Vector2i) -> bool:
	if not fog_enabled:
		return true
	if c.x < 0 or c.x >= W or c.y < 0 or c.y >= H:
		return false
	return state[c.y * W + c.x] != Vis.UNEXPLORED

func is_world_visible(pos: Vector2) -> bool:
	var c := Vector2i(floori(pos.x / float(TS)), floori(pos.y / float(TS)))
	return is_cell_visible(c)

func get_cell_vis(x: int, y: int) -> int:
	if not fog_enabled:
		return Vis.VISIBLE
	if x < 0 or x >= W or y < 0 or y >= H:
		return Vis.UNEXPLORED
	return state[y * W + x]

func _sync_image() -> void:
	for y in range(H):
		for x in range(W):
			var v: int = state[y * W + x]
			if v == Vis.VISIBLE:
				_img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
			elif v == Vis.SHROUD:
				_img.set_pixel(x, y, Color(0.02, 0.03, 0.05, 0.56))
			else:
				_img.set_pixel(x, y, Color(0.01, 0.02, 0.03, 0.96))
	_tex.update(_img)
