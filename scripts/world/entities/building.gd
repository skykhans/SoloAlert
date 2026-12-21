class_name Building
extends EntityBase
## Represents a placed structure: economy, production, radar, superweapon, or active defense turret.

const RALLY_STRUCTURES := {"barracks": true, "war_factory": true, "dock": true, "airfield": true, "air_base": true, "cloning_center": true}
const Visuals := preload("res://scripts/world/entities/building_visuals.gd")
const BaseTransition := preload("res://scripts/world/entities/base_transition.gd")
const Cursors := preload("res://scripts/ui/battle_cursors.gd")

var oil_timer := 5.0
var drop_left := GameData.SUPPORT_COOLDOWN
var _intake_timer := 0.0
var producing := false
var servicing_count := 0
var servicing_unit: Unit
var grid_origin: Vector2i = Vector2i.ZERO
var grid_size: Vector2i = Vector2i(2, 2)
var power_delta: int = 0
var cost: int = 300
var is_primary: bool = false
var is_repairing: bool = false:
	set(value):
		if is_repairing == value: return
		is_repairing = value
		queue_redraw()
var _cover_tick := 0.0
var _cutaway: ShaderMaterial
var reinforce_group := -1
var rally_point: Vector2 = Vector2.ZERO
var def_data: Dictionary = {}

var _needs_power: bool = false
var _is_facility: bool = false
var _has_weapon: bool = false
var _is_aa_intercept: bool = false
var _provides: String = ""
var _sprite: Sprite2D
var machinery: Visuals
var _visual_size: Vector2
var _repair_credit := 0.0
var _turret_angle: float = 0.0
var _smoke_timer: float = 0.0
var _power_blink_cd: float = 0.0
var _relay_frame := -1
var _build_flash := 0.0
var _b_bucket: int = -1
var _b_bucket_idx: int = -1

const _STAR_OFFSETS: PackedVector2Array = [
	Vector2(0.0, -5.0), Vector2(1.352, -1.861), Vector2(4.755, -1.545), Vector2(2.187, 0.711), Vector2(2.939, 4.045),
	Vector2(0.0, 2.3), Vector2(-2.939, 4.045), Vector2(-2.187, 0.711), Vector2(-4.755, -1.545), Vector2(-1.352, -1.861),
]

func is_building() -> bool:
	return true

func can_gain_xp() -> bool:
	return _has_weapon

func setup(b_id: String, b_team: int, b_faction: String, origin: Vector2i, world: Node) -> void:
	entity_id = b_id
	world_ref = world
	team = b_team
	faction = b_faction
	def_data = GameData.faction_item(GameData.BUILDINGS[b_id], faction, "")
	capacity = def_data.get("capacity", 0)
	display_name = str(def_data.get("name", b_id))
	grid_origin = origin
	grid_size = def_data.get("size", Vector2i(2, 2))
	cost = int(def_data.get("cost", 300))
	base_max_hp = float(def_data.get("hp", 500))
	max_hp = base_max_hp
	hp = max_hp
	xp_reward = maxf(180.0, float(cost) * 0.45)
	power_delta = int(def_data.get("power", 0))
	sight_range = int(def_data.get("sight", 6))
	armor_type = str(def_data.get("armor", "building"))
	radius = float(maxi(grid_size.x, grid_size.y) * GameData.TILE_SIZE) * 0.45

	_needs_power = bool(def_data.get("requires_power", false)) or b_id == "radar" or b_id == "airfield"
	_is_facility = Logistics.FACILITY_SET.has(b_id)
	_has_weapon = def_data.has("weapon")
	_is_aa_intercept = _has_weapon and bool(def_data["weapon"].get("air_only", false))
	_provides = str(def_data.get("provides", ""))

	var ts: int = GameData.TILE_SIZE
	position = Vector2(origin.x * ts + grid_size.x * ts * 0.5, origin.y * ts + grid_size.y * ts * 0.5)
	_reset_rally_point()

	var urban: bool = entity_id == "outpost" and world.battle_map.map_id == "metro"
	_sprite = _battle_sprite(SpriteAtlas.city_texture(origin) if urban else SpriteAtlas.get_building_texture(entity_id, faction))
	var base := Vector2(grid_size) * ts
	_visual_size = Visuals.sprite_size(base)
	_sprite.scale = _visual_size / _sprite.texture.get_size()
	_sprite.position.y = (base.y - _visual_size.y) * 0.5
	add_child(_sprite)
	if entity_id != "wall":
		machinery = Visuals.new(self)
		machinery.modulate = _sprite.modulate
		add_child(machinery)
		if entity_id in Visuals.MOUNTS: reveal_construction(0.0)

func reveal_construction(left := 0.6) -> void:
	_build_flash = left
	var size := _sprite.texture.get_size()
	var cut := floorf(size.y * maxf(0.9 * left / 0.6, Visuals.MOUNTS.get(entity_id, 0.0)))
	_sprite.region_enabled = cut > 0
	_sprite.region_rect = Rect2(0, cut, size.x, size.y - cut)
	_sprite.position.y = get_pixel_half_size().y - (size.y - cut) * _sprite.scale.y * 0.5
	queue_redraw()
	if machinery: machinery.queue_redraw()

func unload_queue() -> Array[Unit]:
	var waiting: Array[Unit] = []
	var reach := radius + 32.0
	var reach2 := reach * reach
	for u: Unit in world_ref.nearby_units(position, reach):
		if u.order_mode != Unit.OrderMode.RETURN_ORE or u.target_refinery != self or u.unload_since < 0.0: continue
		if u.team != team or not u.is_alive or u.chrono_lock > 0.0 or u.position.distance_squared_to(position) > reach2: continue
		waiting.append(u)
	waiting.sort_custom(func(a: Unit, b: Unit):
		return a.unload_since < b.unload_since if a.unload_since != b.unload_since else a.get_index() < b.get_index())
	return waiting

func production_line() -> String:
	return "factory_%d_%d" % [grid_origin.x, grid_origin.y]

func supports_rally() -> bool:
	return RALLY_STRUCTURES.has(entity_id)

func default_rally_point() -> Vector2:
	return position if entity_id in ["airfield", "air_base", "dock"] else position + Vector2(0, get_pixel_half_size().y + 38.0)

func _reset_rally_point() -> void:
	rally_point = default_rally_point()

func capture_by(new_team: int) -> void:
	team = new_team
	if not demolition.is_empty() and world_ref.allied(team, demolition.team): disarm()
	if entity_id == "airstrip": drop_left = GameData.SUPPORT_COOLDOWN
	servicing_count = 0
	servicing_unit = null
	_reset_rally_point()
	is_primary = false
	is_repairing = false
	_repair_credit = 0.0
	queue_redraw()

func get_pixel_half_size() -> Vector2:
	return Vector2(grid_size.x * GameData.TILE_SIZE * 0.5, grid_size.y * GameData.TILE_SIZE * 0.5)

func get_selection_rect() -> Rect2:
	var hs: Vector2 = get_pixel_half_size()
	return Rect2(position + Vector2(-_visual_size.x * 0.5, hs.y - _visual_size.y), _visual_size)

func hit_test(point: Vector2) -> bool:
	var hs := get_pixel_half_size()
	if Rect2(position - hs, hs * 2).has_point(point): return true
	if not get_selection_rect().has_point(point): return false
	if entity_id in Visuals.MOUNTS and _build_flash <= 0:
		var local := machinery.to_local(point)
		if absf(local.x - 50) < 26 and local.y < Visuals.MOUNTS[entity_id] * 100: return true
	return _sprite.is_pixel_opaque(_sprite.to_local(point))

func is_powered() -> bool:
	if not _needs_power:
		return true
	if world_ref == null or world_ref.has_sufficient_power(team): return true
	return entity_id == "tesla_coil" and charging_trooper() != null

func charging_trooper() -> Unit:
	for u: Unit in world_ref.nearby_units(position, GameData.UNITS.tesla_trooper.weapon.range):
		if u.target_entity == self and u.charging_in_range(): return u
	return null

func offers_drop() -> bool:
	return team != GameData.Team.NEUTRAL and (entity_id == "airstrip" or (entity_id == "airfield" and world_ref.team_state[team].country == "美国"))

func drop_remaining() -> float:
	return drop_left if entity_id == "airstrip" else world_ref.team_state[team].national_drop

func drop_ready() -> bool:
	return offers_drop() and is_powered() and drop_remaining() <= 0.0

func activate() -> void:
	match entity_id:
		"airstrip", "airfield":
			if team != GameData.Team.PLAYER or not offers_drop(): return
			if not drop_ready():
				world_ref.status_message.emit(tr("SELECTION_DROP_TIMER") % ceili(drop_remaining()) if is_powered() else tr("BUILDING_DROP_POWER"), Color.ORANGE)
				return
			world_ref.set_cursor_mode(BattleWorld.CursorMode.AIRDROP)
			world_ref.status_message.emit(tr("BUILDING_DROP_TARGET"), Color.SKY_BLUE)
		"con_yard":
			if not world_ref.rule_enabled("repack"):
				world_ref.status_message.emit(tr("BUILDING_REPACK_DISABLED"), Color.ORANGE)
				return
			if not demolition.is_empty():
				world_ref.status_message.emit(tr("BUILDING_DEFUSE"), Color.ORANGE)
				return
			var truck: Unit = world_ref.spawn_unit(team, "mcv", position, faction)
			truck.hp = truck.max_hp * get_hp_ratio()
			truck.add_child(BaseTransition.new(self, truck, false))
			world_ref._remove_entity(self)
			world_ref._recompute_power(team)
			world_ref._update_fog()
			if team == GameData.Team.PLAYER: world_ref._add_to_selection(truck)
			world_ref.hud_dirty.emit()
			world_ref.check_elimination(team, position)
		_:
			Logistics.unload(self)
			if entity_id == "outpost" and passengers.is_empty():
				world_ref.capture_building(self, GameData.Team.NEUTRAL)

func take_damage(amount: float, damage_type: String, attacker_team: int, attacker_ref: EntityBase = null) -> void:
	var previous := hp
	super.take_damage(amount, damage_type, attacker_team, attacker_ref)
	if not is_alive or team != GameData.Team.PLAYER or hp == previous: return
	if attacker_team == team:
		is_repairing = false
		return
	if is_repairing: return
	var threshold := max_hp * int(Profile.option("repair_threshold", 0)) / 100.0
	if previous > threshold and hp <= threshold:
		is_repairing = true

func _process(delta: float) -> void:
	if is_queued_for_deletion(): return
	super._process(delta)
	if not is_alive:
		return

	if team == GameData.Team.NEUTRAL:
		_update_damage(delta)
		return
	if _is_facility:
		if entity_id == "service":
			_intake_timer -= delta
			if _intake_timer <= 0.0:
				_intake_timer = 0.75
				Logistics.call_for_repairs(self)
		servicing_count = Logistics.service(self, delta)
	if entity_id == "airstrip" and drop_left > 0.0:
		drop_left = maxf(0.0, drop_left - delta)
		if drop_left == 0.0 and team == GameData.Team.PLAYER:
			world_ref.status_message.emit(tr("BUILDING_AIRPORT_READY"), Color.LIGHT_GREEN)
			world_ref.hud_dirty.emit()
	if entity_id == "oil":
		oil_timer -= delta
		while oil_timer <= 0.0:
			oil_timer += 5.0
			world_ref.add_credits(team, 100)
	if not passengers.is_empty():
		Logistics.heal_passengers(passengers, delta)
		advance_cooldown(delta)
		if _fire_cd <= 0.0:
			var fired := false
			for person in passengers:
				var u_def: Dictionary = GameData.UNITS[person.id]
				var w: Dictionary = u_def.get("deployed_weapon", u_def.get("weapon", {})) if str(person.id) == "gi" else u_def.get("weapon", {})
				if w.is_empty(): continue
				var target: EntityBase = world_ref.find_best_target(position, float(w["range"]) + 50.0, team, true, w)
				if target != null:
					world_ref.fire_weapon(self, target, w, position)
					fired = true
			if fired:
				_fire_cd += 1.0
	if _build_flash > 0.0:
		reveal_construction(maxf(0.0, _build_flash - delta))

	if is_repairing:
		var requested := minf(max_hp - hp, 48.0 * delta)
		var cost_req := maxi(0, ceili((requested - _repair_credit) / 4.0 - 0.000001))
		var paid := mini(cost_req, world_ref.get_credits(team))
		if paid > 0:
			world_ref.spend_credits(team, paid)
			_repair_credit += 4.0 * paid
		var amount := minf(requested, _repair_credit)
		_repair_credit -= amount
		heal(amount)
		if is_equal_approx(hp, max_hp):
			hp = max_hp
			is_repairing = false
		elif paid < cost_req:
			is_repairing = false

	_update_damage(delta)

	# Active turret defense logic
	if _has_weapon:
		_process_defense_weapon(delta)

	var online := is_powered()
	if machinery:
		machinery.advance(delta, online)
	if not online:
		_power_blink_cd -= delta
		if _power_blink_cd <= 0.0:
			_power_blink_cd = 0.16
			queue_redraw()
	else:
		if _power_blink_cd > 0.0: queue_redraw()
		_power_blink_cd = 0.0

func _reveal_behind() -> void:
	var bounds := get_selection_rect()
	var opening := Rect2()
	for unit: Unit in world_ref.nearby_units(position, _visual_size.y + 32.0):
		if not unit.visible or unit.is_air or not unit.is_alive or unit.position.y >= position.y: continue
		if not world_ref.allied(0, unit.team) and not world_ref.spotted(unit, 0): continue
		var rect := unit.get_selection_rect()
		if not bounds.intersects(rect): continue
		opening = rect if not opening.has_area() else opening.merge(rect)
	if not opening.has_area():
		if _cutaway != null: _sprite.material = SpriteAtlas.detail_material
		return
	if _cutaway == null: _cutaway = SpriteAtlas.detail_material.duplicate()
	_sprite.material = _cutaway
	var mid := opening.get_center()
	var reach := opening.size * 0.68 + Vector2(7, 8)
	_cutaway.set_shader_parameter("cutaway", Vector4(mid.x, mid.y, reach.x, reach.y))

func _update_damage(delta: float) -> void:
	if visible and machinery != null and world_ref.animation_bounds.has_point(position):
		_cover_tick -= delta
		if _cover_tick <= 0:
			_cover_tick = 0.085
			_reveal_behind()
	var health := get_hp_ratio()
	var stage := 3 if health < 0.25 else 2 if health < 0.55 else 1 if health < 0.8 else 0
	var tint := Color("906958") if stage == 3 else Color("c3b8a9") if stage == 2 else Color.WHITE
	if _sprite.self_modulate != tint: _sprite.self_modulate = tint
	if machinery and machinery.damage_stage != stage:
		machinery.damage_stage = stage
		machinery.queue_redraw()
	if stage < 2 or not visible: return
	_smoke_timer -= delta
	if _smoke_timer > 0.0: return
	_smoke_timer = 0.18 if stage == 3 else 0.48
	if not world_ref.fx._visible_rect().has_point(position): return
	if machinery and team == GameData.Team.NEUTRAL: machinery.queue_redraw()
	var vent := Vector2.ZERO
	if machinery:
		vent = machinery.position + machinery.scale * Visuals.BREACHES[int(world_ref.elapsed_time * 5) % (2 if stage == 3 else 1)]
	world_ref.fx.spawn_smoke(position + vent, stage == 3, true)

func _process_defense_weapon(delta: float) -> void:
	if _relay_frame == Engine.get_process_frames(): return
	advance_cooldown(delta)
	if not is_powered():
		return
	if _fire_cd > 0.0 or world_ref == null:
		return
	var w: Dictionary = def_data["weapon"]
	if _is_aa_intercept and world_ref.fx.has_interceptables() and world_ref.fx.intercept(self, w):
		_fire_cd += float(w.cooldown) * get_cooldown_mult()
		return
	var w_range: float = float(w["range"])
	var target: EntityBase = world_ref.find_best_target(position, w_range, team, true, w)
	if target == null:
		return

	aim_defense(target.position)
	_fire_cd += float(w["cooldown"]) * get_cooldown_mult()
	var dmg: float = float(w["damage"]) * get_damage_mult()
	if entity_id == "tesla_coil" and world_ref.has_sufficient_power(team):
		var helper := charging_trooper()
		if helper != null:
			dmg += helper.def_data.weapon.damage * helper.get_damage_mult()
			world_ref.fx.spawn_tesla_arc(helper.position, position, 3.0)

	if entity_id == "prism_tower":
		var helpers: Array[Building] = world_ref.get_nearby_prism_towers(self, 230.0)
		dmg *= 1.0 + helpers.size() * 0.40
		for h_tower in helpers:
			h_tower._relay_frame = Engine.get_process_frames()
			h_tower._fire_cd = h_tower.def_data.weapon.cooldown * h_tower.get_cooldown_mult()
			h_tower.aim_defense(position)
			h_tower.queue_redraw()
			world_ref.fx.spawn_beam(h_tower._emitter(), _emitter(), Color(0.55, 0.92, 1.0), 2.5)

	var muzzle := _emitter()
	if entity_id != "prism_tower" and entity_id != "tesla_coil":
		muzzle += Vector2.from_angle(_turret_angle) * radius * 0.65
	world_ref.fire_weapon(self, target, w, muzzle, dmg)
	queue_redraw()

func aim_defense(point: Vector2) -> void:
	_turret_angle = position.angle_to_point(point)
	machinery.fire()

func visual_muzzle() -> Vector2:
	return position + machinery.position + machinery.muzzle() * machinery.scale

func _emitter() -> Vector2:
	var height := 0.86 if entity_id == "prism_tower" else 0.91 if entity_id == "tesla_coil" else 0.55
	return position + Vector2(0, get_pixel_half_size().y - _visual_size.y * height)

func _on_destroyed(attacker_team: int) -> void:
	if not passengers.is_empty() and world_ref != null:
		for person in passengers:
			person.hp = minf(person.hp, maxf(10.0, person.hp * 0.45))
		Logistics.unload(self)
		Logistics.lose_passengers(self, attacker_team)
	if world_ref != null and world_ref.fx != null:
		if visible and entity_id != "wall": world_ref.fx.collapse(self)
		world_ref.fx.spawn_explosion(position, radius * 1.45, true)
		if bool(def_data.get("explode_on_death", false)):
			world_ref.fx.spawn_nuke_blast(position, 175.0)
			world_ref.apply_area_damage(position, 175.0, 420.0, "siege", attacker_team)

func _draw() -> void:
	if is_queued_for_deletion(): return
	var hs: Vector2 = get_pixel_half_size()
	# The sprite's bottom vertex sits on the near corner of its projected base.
	var foot := Vector2(0, hs.y * 0.38)
	if entity_id != "wall" and _sprite.visible:
		var palette: Array = GameData.WorldDefs.LANDSCAPES[world_ref.battle_map.map_id]
		var extent := Vector2(1.58, 1.10) * hs
		draw_texture_rect(SpriteAtlas.foundation, Rect2(foot - extent, extent * 2.0), false, Color(palette[1], 0.85))
		extent = Vector2(1.28, 0.76) * hs
		draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(foot - extent, extent * 2.0), false, Color("091219a0"))
	if entity_id == "war_factory":
		var exit := machinery.door_exit()
		for side in [-1, 1]:
			var start := exit + Vector2(side * 9, 0)
			var end := Vector2(side * 9, hs.y + 23)
			draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(end - Vector2(7, 20), Vector2(14, 40)), false, Color("332a1b48"))
			draw_dashed_line(start, end, Color("28231b59"), 4, 2)
	if _sprite.visible:
		var ground := Transform2D(Vector2.RIGHT, Vector2(-0.29, -0.16), foot)
		draw_set_transform_matrix(ground)
		var height := _visual_size.y * (1.0 - _build_flash * 1.5)
		draw_texture_rect(_sprite.texture, Rect2(-_visual_size.x * 0.5, -height, _visual_size.x, height), false, Color(0.03, 0.05, 0.09, 0.24))
		_draw_contact(_sprite, Vector2(0.6, 1.8), Color("151211b8"))
	var roof := hs.y - _visual_size.y
	if not is_powered():
		draw_circle(Vector2(0, roof + 8), 7.0, Color(0.1, 0.1, 0.1, 0.85))
		var pulse: float = 0.6 + 0.4 * sin(Time.get_ticks_msec() * 0.01)
		draw_line(Vector2(2, roof + 2), Vector2(-3, roof + 8), Color(1.0, 0.85, 0.1, pulse), 2.0)
		draw_line(Vector2(-3, roof + 8), Vector2(2, roof + 8), Color(1.0, 0.85, 0.1, pulse), 2.0)
		draw_line(Vector2(2, roof + 8), Vector2(-2, roof + 14), Color(1.0, 0.85, 0.1, pulse), 2.0)

	if is_repairing:
		var pivot := Vector2(_visual_size.x * 0.5 + 2, roof + 10)
		var swing := sin(world_ref.elapsed_time * 8.0) * 0.55
		draw_set_transform_matrix(RTSCamera.sprite_transform(pivot, swing))
		draw_texture_rect(Cursors.wrench, Rect2(-6, -6, 19, 19), false)
		draw_set_transform(Vector2.ZERO)

	if is_primary:
		var badge := Vector2(-hs.x * 0.66, roof + 11)
		draw_circle(badge, 6.0, Color("121d28ce"))
		draw_set_transform(badge)
		draw_colored_polygon(_STAR_OFFSETS, Color("ffcf48"))
		draw_set_transform(Vector2.ZERO)

	if selected and team == GameData.Team.PLAYER and rally_point != position and supports_rally():
		var local_rally: Vector2 = to_local(rally_point)
		draw_dashed_line(Vector2.ZERO, local_rally, Color(0.35, 0.95, 0.45, 0.85), 1.5, 6.0)
		draw_circle(local_rally, 4.0, Color(0.35, 0.95, 0.45))

	draw_set_transform(Vector2(0, hs.y - _visual_size.y * 0.5))
	_draw_selection_and_hp(_visual_size * 0.5, _visual_size.x - 6.0)
