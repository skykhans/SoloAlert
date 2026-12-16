extends Node2D

var world: BattleWorld
var crates: Array = []
var next_drop := 45.0
var weather := 0
var night := false
var objective := ""
var deadline := 0.0
var rng := RandomNumberGenerator.new()
var tick_left := 0.0

func reset(map_seed: int) -> void:
	rng.seed = map_seed
	crates.clear()
	next_drop = 45.0
	weather = 0
	night = false
	objective = ""
	deadline = 0.0
	tick_left = 0.0
	world.modulate = Color.WHITE
	queue_redraw()

func tick(delta: float) -> void:
	tick_left -= delta
	if tick_left > 0: return
	tick_left = 0.25
	var t := world.elapsed_time
	night = fmod(t, 240.0) >= 150.0
	weather = int(t / 60.0) % 3
	world.modulate = (Color(0.64,0.72,0.91) if night else Color.WHITE) * [Color.WHITE, Color(0.88,0.93,1.0), Color(0.89,0.89,0.89)][weather]
	if t >= next_drop:
		next_drop += 65.0
		var cell := world.battle_map.find_nearest_walkable(Vector2i(rng.randi_range(16, 68), rng.randi_range(16, 68)), 14)
		if world.battle_map.is_walkable_tile(cell):
			if crates.size() == 4: crates.pop_front()
			crates.append({"pos": world.battle_map.cell_to_world(cell), "kind":rng.randi_range(0, 2)})
			world.status_message.emit("补给箱抵达地图 (%d, %d)，派地面单位拾取" % [cell.x,cell.y], Color.GOLD)
		if objective == "":
			var sites := world.get_team_buildings(GameData.Team.NEUTRAL)
			if not sites.is_empty():
				objective = sites[rng.randi_range(0, sites.size() - 1)].entity_id
				deadline = t + 100.0
	if objective != "":
		if t > deadline: objective = ""
		elif world.has_building_type(0, objective):
			world.add_credits(0, 750)
			world.status_message.emit("额外任务完成 · +$750", Color.GOLD)
			objective = ""
		elif not world.has_building_type(GameData.Team.NEUTRAL, objective): objective = ""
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
			break
	queue_redraw()

func caption() -> String:
	var text: String = ("夜间" if night else "白天") + " · " + ["晴", "雨", "雾"][weather]
	if objective != "":
		var site := world.find_first_building(GameData.Team.NEUTRAL, objective)
		if site != null:
			text += "   占领%s (%d,%d)  %d秒  +$750" % [site.display_name, site.grid_origin.x, site.grid_origin.y, ceili(deadline - world.elapsed_time)]
	return text

func _draw() -> void:
	for item in crates:
		var pos: Vector2 = item.pos
		draw_circle(pos, 20, Color(1, 0.75, 0, 0.3))
		draw_rect(Rect2(pos - Vector2(11, 9), Vector2(22, 18)), Color("905733"))
		draw_rect(Rect2(pos - Vector2(11, 9), Vector2(22, 18)), Color.GOLD, false, 2)
		draw_line(pos - Vector2(0,9), pos + Vector2(0,9), Color.GOLD, 3)
	if weather == 1:
		for i in 1150:
			var p := Vector2((i * 2137) % 2688, fmod(i * 359 + world.elapsed_time * 195.0, 2688))
			draw_line(p, p + Vector2(-3, 12), Color(0.75, 0.90, 1.0, 0.34))
