extends Node2D

var world: BattleWorld
var crates: Array = []
var next_drop := 45.0
var rng := RandomNumberGenerator.new()
var tick_left := 0.0

func reset(map_seed: int) -> void:
	rng.seed = map_seed
	crates.clear()
	next_drop = 45.0
	tick_left = 0.0
	queue_redraw()

func tick(delta: float) -> void:
	tick_left -= delta
	if tick_left > 0: return
	tick_left = 0.25
	var t := world.elapsed_time
	if t >= next_drop:
		next_drop += 65.0
		var cell := world.battle_map.find_nearest_walkable(Vector2i(rng.randi_range(16, 68), rng.randi_range(16, 68)), 14)
		if world.battle_map.is_walkable_tile(cell):
			if crates.size() == 4: crates.pop_front()
			crates.append({"pos": world.battle_map.cell_to_world(cell), "kind":rng.randi_range(0, 2)})
			world.status_message.emit("补给箱抵达地图 (%d, %d)，派地面单位拾取" % [cell.x,cell.y], Color.GOLD)
	for item in crates.duplicate():
		for unit in world.units:
			if unit.is_air or item.pos.distance_to(unit.position) > 36: continue
			match int(item.kind):
				0: world.add_credits(unit.team, 500)
				1: unit.heal(unit.max_hp)
				2: unit.iron_curtain_timer = 12.0
			world.fx.spawn_popup(item.pos, ["+$500", "维修完成", "护盾 12 秒"][item.kind], Color.GOLD)
			crates.erase(item)
			break
	queue_redraw()

func _draw() -> void:
	for item in crates:
		var pos: Vector2 = item.pos
		draw_circle(pos, 20, Color(1, 0.75, 0, 0.3))
		draw_rect(Rect2(pos - Vector2(11, 9), Vector2(22, 18)), Color("905733"))
		draw_rect(Rect2(pos - Vector2(11, 9), Vector2(22, 18)), Color.GOLD, false, 2)
		draw_line(pos - Vector2(0,9), pos + Vector2(0,9), Color.GOLD, 3)
