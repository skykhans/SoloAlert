class_name Building
extends EntityBase
## Represents a placed structure: economy, production, radar, superweapon, or active defense turret.

var oil_timer := 5.0
var drop_left := GameData.SUPPORT_COOLDOWN
var servicing_count := 0
var servicing_unit: Unit
var grid_origin: Vector2i = Vector2i.ZERO
var grid_size: Vector2i = Vector2i(2, 2)
var power_delta: int = 0
var cost: int = 300
var is_primary: bool = false
var is_repairing: bool = false
var rally_point: Vector2 = Vector2.ZERO
var def_data: Dictionary = {}

var _sprite: Sprite2D
var _dish_sprite: Sprite2D
var _repair_credit := 0.0
var _turret_angle: float = 0.0
var _smoke_timer: float = 0.0
var _relay_frame := -1
var _build_flash: float = 0.35

func is_building() -> bool:
	return true

func can_gain_xp() -> bool:
	return def_data.has("weapon")

func setup(b_id: String, b_team: int, b_faction: String, origin: Vector2i, world: Node) -> void:
	entity_id = b_id
	team = b_team
	faction = b_faction
	world_ref = world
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

	var ts: int = GameData.TILE_SIZE
	position = Vector2(origin.x * ts + grid_size.x * ts * 0.5, origin.y * ts + grid_size.y * ts * 0.5)
	_reset_rally_point()

	_sprite = Sprite2D.new()
	_sprite.texture = SpriteAtlas.get_building_texture(entity_id, faction)
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_sprite)

	if def_data.get("provides") == "radar":
		_dish_sprite = Sprite2D.new()
		_dish_sprite.texture = SpriteAtlas.get_misc("radar_dish")
		_dish_sprite.position = Vector2(0, -33 if entity_id == "airfield" else -2)
		add_child(_dish_sprite)

func unload_queue() -> Array[Unit]:
	var waiting: Array[Unit] = []
	var reach := radius + 32.0
	for u: Unit in world_ref.nearby_units(position, reach):
		if u.order_mode != Unit.OrderMode.RETURN_ORE or u.target_refinery != self or u.unload_since < 0.0: continue
		if u.team != team or not u.is_alive or u.chrono_lock > 0.0 or u.position.distance_to(position) > reach: continue
		waiting.append(u)
	waiting.sort_custom(func(a: Unit, b: Unit):
		return a.unload_since < b.unload_since if a.unload_since != b.unload_since else a.get_index() < b.get_index())
	return waiting

func supports_rally() -> bool:
	return entity_id in ["barracks", "war_factory", "dock", "airfield", "cloning_center"]

func _reset_rally_point() -> void:
	rally_point = position if entity_id in ["airfield", "dock"] else position + Vector2(0, get_pixel_half_size().y + 38.0)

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
	return Rect2(global_position - hs, hs * 2.0)

func is_powered() -> bool:
	if not bool(def_data.get("requires_power", false)) and entity_id not in ["radar", "airfield"]:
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
				world_ref.status_message.emit("空降准备中 · 还需 %d 秒" % ceili(drop_remaining()) if is_powered() else "断电暂停空降", Color.ORANGE)
				return
			world_ref.set_cursor_mode(BattleWorld.CursorMode.AIRDROP)
			world_ref.status_message.emit("左键选择空降区，右键取消", Color.SKY_BLUE)
		"con_yard":
			if not demolition.is_empty():
				world_ref.status_message.emit("先派工程师解除定时装置", Color.ORANGE)
				return
			var truck: Unit = world_ref.spawn_unit(team, "mcv", position, faction)
			truck.hp = truck.max_hp * get_hp_ratio()
			world_ref._remove_entity(self)
			world_ref._recompute_power(team)
			world_ref._update_fog()
			world_ref._add_to_selection(truck)
			world_ref.hud_dirty.emit()
		_:
			Logistics.unload(self)
			if entity_id == "outpost" and passengers.is_empty():
				world_ref.capture_building(self, GameData.Team.NEUTRAL)

func _process(delta: float) -> void:
	if is_queued_for_deletion(): return
	super._process(delta)
	if not is_alive:
		return

	if team == GameData.Team.NEUTRAL: return
	servicing_count = Logistics.service(self, delta)
	if entity_id == "airstrip" and drop_left > 0:
		drop_left = maxf(0.0, drop_left - delta)
		if drop_left == 0.0 and team == GameData.Team.PLAYER:
			world_ref.status_message.emit("科技机场空降就绪 · 选中机场后按部署键", Color.LIGHT_GREEN)
			world_ref.hud_dirty.emit()
	if entity_id == "oil":
		oil_timer -= delta
		while oil_timer <= 0.0:
			oil_timer += 5.0
			world_ref.add_credits(team, 100)
	if not passengers.is_empty():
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
		_build_flash = maxf(0.0, _build_flash - delta)
		if _sprite != null:
			var s: float = lerpf(1.0, 0.88, _build_flash / 0.35)
			_sprite.scale = Vector2(s, s)

	# Radar dish animation when powered
	if _dish_sprite != null and is_powered():
		_dish_sprite.rotation += delta * 1.6

	if is_repairing:
		# One credit buys four HP. Keep unused HP across frames and pauses.
		var requested := minf(max_hp - hp, 48.0 * delta)
		var cost := maxi(0, ceili((requested - _repair_credit) / 4.0 - 0.000001))
		var paid := mini(cost, world_ref.get_credits(team))
		if paid > 0:
			world_ref.spend_credits(team, paid)
			_repair_credit += 4.0 * paid
		var amount := minf(requested, _repair_credit)
		_repair_credit -= amount
		heal(amount)
		if is_equal_approx(hp, max_hp):
			hp = max_hp
			is_repairing = false
		elif paid < cost:
			is_repairing = false

	# Damage smoke
	if get_hp_ratio() < 0.55:
		_smoke_timer -= delta
		if _smoke_timer <= 0.0:
			_smoke_timer = 0.22 if get_hp_ratio() < 0.25 else 0.48
			if world_ref != null and world_ref.fx != null:
				var off := Vector2(randf_range(-radius * 0.5, radius * 0.5), randf_range(-radius * 0.5, radius * 0.5))
				world_ref.fx.spawn_smoke(global_position + off, get_hp_ratio() < 0.25)

	# Active turret defense logic
	if def_data.has("weapon"):
		_process_defense_weapon(delta)

	if selected or is_repairing:
		queue_redraw()

func _process_defense_weapon(delta: float) -> void:
	if _relay_frame == Engine.get_process_frames(): return
	advance_cooldown(delta)
	if not is_powered():
		return
	if _fire_cd > 0.0 or world_ref == null:
		return
	var w: Dictionary = def_data["weapon"]
	if world_ref.fx.intercept(self, w):
		_fire_cd += float(w.cooldown) * get_cooldown_mult()
		return
	var w_range: float = float(w["range"])
	var target: EntityBase = world_ref.find_best_target(global_position, w_range, team, true, w)
	if target == null:
		return

	_turret_angle = global_position.angle_to_point(target.global_position)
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
			h_tower._turret_angle = h_tower.global_position.angle_to_point(global_position)
			h_tower.queue_redraw()
			world_ref.fx.spawn_beam(h_tower.global_position, global_position, Color(0.55, 0.92, 1.0), 2.5)

	world_ref.fire_weapon(self, target, w, global_position, dmg)
	queue_redraw()

func _on_destroyed(attacker_team: int) -> void:
	if not passengers.is_empty() and world_ref != null:
		for person in passengers:
			person.hp = minf(person.hp, maxf(10.0, person.hp * 0.45))
		Logistics.unload(self)
		Logistics.lose_passengers(self, attacker_team)
	if world_ref != null and world_ref.fx != null:
		world_ref.fx.spawn_explosion(global_position, radius * 1.45, true)
		if bool(def_data.get("explode_on_death", false)):
			# Nuclear reactor meltdown!
			world_ref.fx.spawn_nuke_blast(global_position, 175.0)
			world_ref.apply_area_damage(global_position, 175.0, 420.0, "siege", attacker_team)

func _draw() -> void:
	var hs: Vector2 = get_pixel_half_size()
	# Grounded 2.5D contact shadow under building footprint
	draw_rect(Rect2(-hs.x + 4, hs.y - 1, hs.x * 2.0 - 2, 6), Color(0.0, 0.0, 0.0, 0.42))
	draw_rect(Rect2(hs.x - 1, -hs.y + 4, 6, hs.y * 2.0 - 2), Color(0.0, 0.0, 0.0, 0.35))
	# Turret barrel overlay for pillbox / sentry gun / flak cannon / patriot
	if entity_id in ["pillbox", "sentry_gun", "flak_cannon", "patriot", "grand_cannon"]:
		var dir := Vector2.RIGHT.rotated(_turret_angle)
		if entity_id == "grand_cannon":
			draw_line(Vector2.ZERO, dir * 37, Color("242b32"), 10)
			draw_line(Vector2.ZERO, dir * 37, Color("a9b6c2"), 6)
			draw_line(dir * 31, dir * 37, Color("374553"), 9)
		elif entity_id == "flak_cannon":
			var perp := dir.orthogonal() * 3.0
			draw_line(perp, perp + dir * 13.0, Color(0.18, 0.20, 0.24), 3.0)
			draw_line(-perp, -perp + dir * 13.0, Color(0.18, 0.20, 0.24), 3.0)
		elif entity_id == "patriot":
			draw_line(-dir * 3.0, dir * 11.0, Color(0.75, 0.80, 0.88), 5.0)
			draw_circle(dir * 10.0, 2.2, Color(0.95, 0.28, 0.22))
		else:
			draw_line(Vector2.ZERO, dir * 13.0, Color(0.18, 0.20, 0.24), 4.0)
			draw_line(Vector2.ZERO, dir * 13.0, Color(0.65, 0.68, 0.72), 2.0)

	# Low power warning badge
	if not is_powered():
		draw_circle(Vector2(0, -hs.y + 8), 7.0, Color(0.1, 0.1, 0.1, 0.85))
		var pulse: float = 0.6 + 0.4 * sin(Time.get_ticks_msec() * 0.01)
		draw_line(Vector2(2, -hs.y + 2), Vector2(-3, -hs.y + 8), Color(1.0, 0.85, 0.1, pulse), 2.0)
		draw_line(Vector2(-3, -hs.y + 8), Vector2(2, -hs.y + 8), Color(1.0, 0.85, 0.1, pulse), 2.0)
		draw_line(Vector2(2, -hs.y + 8), Vector2(-2, -hs.y + 14), Color(1.0, 0.85, 0.1, pulse), 2.0)

	# Repair icon badge
	if is_repairing:
		draw_circle(Vector2(hs.x - 9, -hs.y + 9), 7.0, Color(0.1, 0.4, 0.15, 0.9))
		draw_line(Vector2(hs.x - 13, -hs.y + 9), Vector2(hs.x - 5, -hs.y + 9), Color(0.4, 1.0, 0.5), 2.5)
		draw_line(Vector2(hs.x - 9, -hs.y + 5), Vector2(hs.x - 9, -hs.y + 13), Color(0.4, 1.0, 0.5), 2.5)

	# Primary building star badge
	if is_primary:
		draw_circle(Vector2(-hs.x + 8, -hs.y + 8), 5.0, Color(0.98, 0.78, 0.18))

	# Rally point line when selected
	if selected and team == GameData.Team.PLAYER and rally_point != position and supports_rally():
		var local_rally: Vector2 = to_local(rally_point)
		draw_dashed_line(Vector2.ZERO, local_rally, Color(0.35, 0.95, 0.45, 0.85), 1.5, 6.0)
		draw_circle(local_rally, 4.0, Color(0.35, 0.95, 0.45))

	_draw_selection_and_hp(hs, float(grid_size.x * GameData.TILE_SIZE) - 6.0)
