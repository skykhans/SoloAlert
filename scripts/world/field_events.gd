extends Node2D
## Manages periodic supply crate drops and ground unit pickup effects.

var world: BattleWorld
var crates: Array = []
var next_drop := 45.0
var rng := RandomNumberGenerator.new()
var tick_left := 0.0

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

func reset(map_seed: int) -> void:
	rng.seed = map_seed
	crates.clear()
	next_drop = 45.0
	tick_left = 0.0
	queue_redraw()

func tick(delta: float) -> void:
	tick_left -= delta
	if tick_left > 0.0:
		return
	tick_left = 0.25
	var dirty := false
	if world.elapsed_time >= next_drop:
		next_drop += 65.0
		var far_edge := world.battle_map.side - 16
		var cell := world.battle_map.find_nearest_walkable(Vector2i(rng.randi_range(16, far_edge), rng.randi_range(16, far_edge)), 14)
		if world.battle_map.is_walkable_tile(cell):
			if crates.size() == 4:
				crates.pop_front()
			crates.append({"pos": world.battle_map.cell_to_world(cell), "kind": rng.randi_range(0, 2)})
			world.status_message.emit(tr("CRATE_ARRIVED") % [cell.x, cell.y], Color.GOLD)
			world.log_event(tr("CRATE_ARRIVED") % [cell.x, cell.y], world.battle_map.cell_to_world(cell), Color.GOLD)
			dirty = true
	if not crates.is_empty():
		var pickup_r2 := 36.0 * 36.0
		for i in range(crates.size() - 1, -1, -1):
			var item: Dictionary = crates[i]
			var cpos: Vector2 = item.pos
			for unit in world.nearby_units(cpos, 36.0):
				if unit.is_air or cpos.distance_squared_to(unit.position) > pickup_r2:
					continue
				match int(item.kind):
					0: world.add_credits(unit.team, 500)
					1: unit.heal(unit.max_hp)
					2: unit.iron_curtain_timer = 12.0
				world.fx.spawn_popup(cpos, ["+$500", tr("CRATE_REPAIR"), tr("CRATE_SHIELD")][item.kind], Color.GOLD)
				crates.remove_at(i)
				dirty = true
				break
	if dirty:
		queue_redraw()

func _draw() -> void:
	for item in crates:
		var pos: Vector2 = item.pos
		var crate := SpriteAtlas.get_misc("supply")
		var size := Vector2(32, 32 / RTSCamera.DEPTH)
		var rect := Rect2(pos - Vector2(0, 5) - size * 0.5, size)
		draw_texture_rect(crate, Rect2(rect.position + Vector2(0.6, 1.8), size), false, Color("081019a0"))
		draw_texture_rect(crate, rect, false)
