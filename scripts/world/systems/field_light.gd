extends Node2D
## Draw below the models using their current atlas frame and local pose.

var world: BattleWorld
var water := Node2D.new()
var lanes := Node2D.new()
var _sites := PackedVector3Array()
var _terrain_version := -1
var _lanes_dirty := true
var _visible_buildings: Array[Building] = []
var clouds := Node2D.new()
var birds := Node2D.new()
var shore: Array[Vector2] = []
var flocks: Array[Dictionary] = []
var sun := Vector2.ZERO
var shade := Color.WHITE

func _ready() -> void:
	z_as_relative = false
	z_index = 7
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	water.z_index = -7
	water.material = ShaderMaterial.new()
	water.material.shader = preload("res://art/shaders/water_reflection.gdshader")
	water.draw.connect(_draw_reflections)
	add_child(water)
	lanes.z_index = -2
	lanes.draw.connect(_draw_lanes)
	add_child(lanes)
	clouds.z_index = 12
	clouds.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	clouds.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	clouds.material = ShaderMaterial.new()
	clouds.material.shader = preload("res://art/shaders/cloud_shadow.gdshader")
	clouds.draw.connect(func(): clouds.draw_texture_rect(SpriteAtlas.get_terrain_grain(), world.animation_bounds, false))
	add_child(clouds)
	birds.z_index = 13
	birds.draw.connect(_draw_birds)
	add_child(birds)

func reset() -> void:
	shore.clear()
	flocks.clear()
	_sites.clear()
	_visible_buildings.clear()
	_terrain_version = -1
	_lanes_dirty = true
	hide()

func mark_lanes_dirty() -> void:
	_lanes_dirty = true

func _coast() -> void:
	var map := world.battle_map
	water.material.set_shader_parameter("coast", map._ground)
	water.material.set_shader_parameter("map_size", map.get_world_size())
	# Cache one gull colony per coastal sector, independent of simulation RNG.
	var sectors := {}
	for y in range(1, map.side - 1, 2):
		for x in range(1, map.side - 1, 2):
			var cell := Vector2i(x,y)
			if map.get_tile(cell) != GameData.TileType.WATER or sectors.has(cell / 18): continue
			for dir: Vector2i in BattleMap.CARDINALS:
				if map.get_tile(cell + dir) == GameData.TileType.WATER: continue
				shore.append(map.cell_to_world(cell))
				sectors[cell / 18] = true
				break

func refresh() -> void:
	if not visible:
		_coast()
		show()
	var sky := world.fx._sky()
	var time := world.elapsed_time
	sun = Vector2(0.47 + 0.17 * cos(time * 0.014), 0.32 + 0.17 * sin(time * 0.014))
	if sky == world.weather.DUSK: sun = Vector2(-0.97, 0.46)
	shade = Color(0.025,0.045,0.08,0.32 if sky <= world.weather.DUSK else 0.14)
	clouds.visible = sky != world.weather.NIGHT
	clouds.modulate.a = 0.17 if sky <= world.weather.DUSK else 0.095
	clouds.material.set_shader_parameter("field_time", time)
	water.material.set_shader_parameter("field_time", time)
	world.spatial.query_buildings_rect(world.animation_bounds, _visible_buildings)
	while not flocks.is_empty() and time - flocks[0].start > 4.0: flocks.pop_front()
	queue_redraw()
	clouds.queue_redraw()
	water.queue_redraw()
	birds.queue_redraw()

func _draw_lanes() -> void:
	var map := world.battle_map
	var terrain: Color = GameData.WorldDefs.LANDSCAPES[map.map_id][1]
	for i in _sites.size():
		var site := _sites[i]
		var start := Vector2(site.x, site.y)
		var reach := 6.5 * BattleMap.TS
		var end := start
		for j in i:
			var other := _sites[j]
			if other.z != site.z: continue
			var point := Vector2(other.x, other.y)
			var distance := point.distance_to(start)
			if distance >= reach: continue
			var clear := true
			for step in range(12, int(distance), 14):
				var cell := map.world_to_cell(start.lerp(point, step / distance))
				if map.get_tile(cell) not in [GameData.TileType.GRASS, GameData.TileType.DIRT, GameData.TileType.ROAD]:
					clear = false
					break
			if clear:
				end = point
				reach = distance
		if end == start: continue
		var across := start.direction_to(end).orthogonal()
		lanes.draw_line(start,end,Color(terrain,0.27),32,true)
		lanes.draw_line(start,end,Color("89837572"),23,true)
		for side: int in [-1,1]:
			var shift := across * side * 7
			lanes.draw_line(start + shift,end + shift,Color("28231d36"),3,true)
			lanes.draw_dashed_line(start + shift,end + shift,Color("332a221d"),4,2)
		for step in range(16,int(reach),13):
			var p := start.lerp(end,step / reach) + across * sin(step * 0.7) * 14
			lanes.draw_texture_rect(SpriteAtlas.ground_shadow,Rect2(p - Vector2(13,11),Vector2(26,22)),false,Color(terrain,0.54))

func _project(layer: Node2D, sprite: Sprite2D, projection: Transform2D, color: Color) -> void:
	var rect := sprite.get_rect()
	var source := sprite.region_rect if sprite.region_enabled else Rect2(Vector2(sprite.frame_coords) * rect.size, rect.size)
	var pose := projection * sprite.transform
	if sprite.flip_h: pose.x = -pose.x
	layer.draw_set_transform_matrix(pose)
	layer.draw_texture_rect_region(sprite.texture, rect, source, color)

func _draw() -> void:
	var bounds := world.animation_bounds
	if _lanes_dirty or _terrain_version != world.battle_map._nav_version:
		_lanes_dirty = false
		var sites := PackedVector3Array()
		for site in world.buildings:
			if not site.visible or not site._sprite.visible: continue
			if site.team != GameData.Team.NEUTRAL and site.grid_size.x >= 2 and site.entity_id != "dock":
				sites.append(Vector3(site.position.x, site.position.y + site.get_pixel_half_size().y * 0.46, site.team))
		if sites != _sites or _terrain_version != world.battle_map._nav_version:
			_sites = sites
			_terrain_version = world.battle_map._nav_version
			lanes.queue_redraw()
	for site in _visible_buildings:
		if not is_instance_valid(site) or not site.is_alive or not site.visible or not site._sprite.visible or not bounds.has_point(site.position): continue
		var foot := site.get_pixel_half_size().y * 0.38
		var axis := -sun * 1.24
		_project(self, site._sprite, Transform2D(Vector2.RIGHT, axis, site.position + (Vector2.DOWN - axis) * foot), shade)
	for u in world.unit_layer._nearby:
		if not is_instance_valid(u) or not u.visible or not u.is_alive or not bounds.has_point(u.position): continue
		if u.is_air or u._is_fleet or u.cloaked or not u._hull_sprite.visible or u.swimming(): continue
		var axis := -sun if u.is_infantry else Vector2.DOWN * 0.62 - sun * 0.56
		var pose := Transform2D(Vector2.RIGHT, axis, u.position + (Vector2.DOWN - axis) * u._exit_offset.y)
		_project(self, u._hull_sprite, pose, Color(shade, shade.a * u.modulate.a))
		if u._turret_sprite and u._turret_sprite.visible: _project(self, u._turret_sprite, pose, Color(shade, shade.a * 0.68 * u.modulate.a))

func _draw_reflections() -> void:
	var map := world.battle_map
	var bounds := world.animation_bounds
	for u in world.unit_layer._nearby:
		if not is_instance_valid(u) or not u._is_naval or u._is_submerged or not u.visible or not u.is_alive: continue
		if not bounds.has_point(u.position): continue
		var pose := Transform2D(Vector2.RIGHT, Vector2.UP * 0.82, u.position + Vector2.DOWN * u._visual_width * 0.17)
		_project(water, u._hull_sprite, pose, Color(0.73,0.86,0.93,0.53))
	for b in _visible_buildings:
		if not is_instance_valid(b) or not b.is_alive or not b.visible or not b._sprite.visible or not bounds.has_point(b.position): continue
		var line := b.get_pixel_half_size().y
		var pose := Transform2D(Vector2.RIGHT, Vector2.UP * 0.72, b.position + Vector2.DOWN * line * 1.5)
		_project(water, b._sprite, pose, Color(0.75,0.83,0.92,0.46))
	var angle := PI / 4.0 if map.side == BattleMap.W else 0.0
	for bridge in map.bridges:
		if not bridge.intact: continue
		var span := map.bridge_span(bridge, angle)
		water.draw_set_transform(bridge.center + Vector2.DOWN * 17, angle)
		var start := Vector2(span.position.x, span.end.y)
		water.draw_line(start, span.end, Color("222a32aa"), 15)
		water.draw_dashed_line(start, span.end, Color("d6a14795"), 5, 9)
		for x in range(8, int(span.size.x), BattleMap.TS):
			var post := start + Vector2(x, 0)
			water.draw_line(post, post + Vector2.DOWN * 11, Color("b2b3a484"), 7)

func startle(point: Vector2, radius: float) -> void:
	if flocks.size() >= 5 or not world.animation_bounds.has_point(point) or not world.fog_of_war.is_world_visible(point): return
	for flock in flocks:
		if point.distance_squared_to(flock.pos) < 160 * 160: return
	var map := world.battle_map
	var cell := map.world_to_cell(point)
	for i in 24:
		var step := Vector2i((Vector2.from_angle(i * 2.4) * (1 + i % 4)).round())
		var pos := map.cell_to_world(cell + step)
		if pos.distance_to(point) > radius + 85 or not map.in_bounds(cell + step): continue
		var tile := map.get_tile(cell + step)
		if tile in [GameData.TileType.TREE, GameData.TileType.WATER] or (tile == GameData.TileType.GRASS and radius >= 30):
			flocks.append({"pos":pos, "start":world.elapsed_time, "axis":point.direction_to(pos), "gull":tile == GameData.TileType.WATER})
			return

func _bird(p: Vector2, phase: float, gull: bool, alpha: float) -> void:
	var wing := Vector2(5.2, sin(phase) * 3.8)
	var color := Color(Color("edf3f1") if gull else Color("23272b"), alpha)
	birds.draw_polyline([p + wing * Vector2(-1,1),p + Vector2(-2,-1),p + Vector2.DOWN,p + Vector2(2,-1),p + wing], color, 1.4, true)

func _draw_birds() -> void:
	var time := world.elapsed_time
	for p in shore:
		if not world.animation_bounds.has_point(p): continue
		for i in 3:
			var phase := time * 0.42 + i * 0.47 + p.x
			_bird(p + Vector2(cos(phase) * 65, sin(phase) * 31 - 48 - i * 9), phase * 17, true, 0.88)
	for flock in flocks:
		for i in 6:
			var t: float = time - flock.start - i * 0.045
			if t <= 0: continue
			var travel: Vector2 = flock.axis.rotated(sin(i * 2.4) * 0.65) * (12 + t * (60 + i * 5))
			_bird(flock.pos + travel + Vector2.UP * 110 * (1 - exp(-t)), t * 14 + i, flock.gull, 1 - smoothstep(2.4,3.65,t))
