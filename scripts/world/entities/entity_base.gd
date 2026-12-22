class_name EntityBase
extends Node2D
## Base class for all tactical buildings and units in SoloAlert.

signal died(entity: EntityBase, killer_team: int)

const Logistics := preload("res://scripts/world/entities/logistics.gd")
const _CORNERS := [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]
const _STAR_OFFSETS: PackedVector2Array = [
	Vector2(0.0, -5.0), Vector2(1.352, -1.861), Vector2(4.755, -1.545), Vector2(2.187, 0.711), Vector2(2.939, 4.045),
	Vector2(0.0, 2.3), Vector2(-2.939, 4.045), Vector2(-2.187, 0.711), Vector2(-4.755, -1.545), Vector2(-1.352, -1.861),
]
var passengers: Array = []
var capacity := 0
var entity_id: String = ""
var display_name: String = ""
var team: int = GameData.Team.PLAYER:
	set(value):
		var prev := team
		team = value
		if world_ref != null:
			_side = world_ref.team_side(value)
			if _registered and prev != value:
				world_ref._on_entity_team_changed(self, prev, value)
			if is_unit() and self._bucket_idx >= 0:
				world_ref.spatial.refresh_unit_side(self)
var _side: int = -1
var _registered: bool = false
var _team_idx: int = -1
var _world_idx: int = -1
var _obs_stamp: int = 0
var faction: String = "allied"
var base_max_hp: float = 100.0
var max_hp: float = 100.0
var hp: float = 100.0
var incoming_damage := 0.0
var armor_type: String = "light"
var sight_range: int = 6
var selected: bool = false
var is_alive: bool = true:
	set(value):
		var prev := is_alive
		is_alive = value
		if prev and not value and _registered and world_ref != null:
			world_ref._unregister_entity(self)
var radius: float = 16.0
var world_ref: BattleWorld

var vet_rank: int = 0:
	set(value):
		vet_rank = value
		if value >= 2:
			_vet_dmg_mult = 1.55
			_vet_cd_mult = 0.65
			_vet_speed_mult = 1.25
			if is_alive and hp < max_hp:
				_wake_process()
		elif value == 1:
			_vet_dmg_mult = 1.25
			_vet_cd_mult = 0.85
			_vet_speed_mult = 1.15
		else:
			_vet_dmg_mult = 1.0
			_vet_cd_mult = 1.0
			_vet_speed_mult = 1.0
var _vet_dmg_mult: float = 1.0
var _vet_cd_mult: float = 1.0
var _vet_speed_mult: float = 1.0
var xp: float = 0.0
var xp_reward: float = 150.0
var last_attacker: EntityBase = null
var iron_curtain_timer: float = 0.0:
	set(value):
		iron_curtain_timer = value
		if value > 0.0:
			_wake_process()
var chrono_slow_timer: float = 0.0:
	set(value):
		chrono_slow_timer = value
		if value > 0.0:
			_wake_process()
var chrono_primed := false
var demolition: Dictionary = {}

var _hit_flash: float = 0.0
var _hit_direction := Vector2.ZERO
var _direction_left := 0.0
var _fire_cd := 0.0

func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

func _battle_sprite(texture: Texture2D) -> Sprite2D:
	var sprite := Sprite2D.new()
	sprite.texture = texture
	sprite.modulate = world_ref.battle_map.ambient
	sprite.material = SpriteAtlas.detail_material
	return sprite

func _wake_process() -> void:
	if not is_processing():
		set_process(true)

func advance_cooldown(delta: float) -> void:
	# Carry only the fraction of the tick in which the cooldown expired.
	_fire_cd = _fire_cd - delta if _fire_cd > 0.0 else 0.0
	if absf(_fire_cd) < 0.000001: _fire_cd = 0.0

func is_building() -> bool:
	return false

func is_unit() -> bool:
	return false

func can_be_hit_by(weapon: Dictionary) -> bool:
	if weapon.get("air_only", false) or weapon.get("infantry_only", false) or weapon.get("vehicle_only", false): return false
	var pt: String = weapon.get("proj_type", "")
	if pt == "charge":
		return team != GameData.Team.NEUTRAL and iron_curtain_timer <= 0.0 and demolition.is_empty()
	if GameData.NON_BUILDING_PROJ.has(pt): return false
	return not weapon.get("naval_only", false) or entity_id == "dock"

func plant_charge(attacker: EntityBase, damage: float) -> void:
	demolition = {"left": GameData.UNITS.demolition.weapon.fuse, "damage": damage, "team": attacker.team, "attacker": attacker}
	_wake_process()
	if team == GameData.Team.PLAYER:
		world_ref.notify_under_attack(self, attacker)
		var response := tr("SELECTION_DEFUSE_ENGINEER") if is_building() else tr("ENTITY_REPAIR")
		world_ref.status_message.emit(tr("ENTITY_BOMB") % [display_name, response], Color.ORANGE)
	queue_redraw()

func disarm() -> void:
	demolition.clear()
	queue_redraw()

func _tick_charge(delta: float) -> void:
	if iron_curtain_timer > 0.0 or world_ref.allied(team, demolition.team):
		disarm()
		return
	demolition.left -= delta
	queue_redraw()
	if demolition.left > 0.0: return
	var weapon: Dictionary = GameData.UNITS.demolition.weapon
	var source: EntityBase = demolition.attacker if is_instance_valid(demolition.attacker) and demolition.attacker.team == demolition.team else null
	world_ref.fx.spawn_explosion(position, weapon.splash, true)
	world_ref.apply_area_damage(position, weapon.splash, demolition.damage, weapon.damage_type, demolition.team, source)
	disarm()

func can_gain_xp() -> bool:
	return false

func get_team_color() -> Color:
	return GameData.COLORS[world_ref.color_index(team)]

func get_damage_mult() -> float:
	return _vet_dmg_mult

func get_cooldown_mult() -> float:
	return _vet_cd_mult

func get_speed_mult() -> float:
	return _vet_speed_mult

func gain_xp(amount: float) -> void:
	if not is_alive or not can_gain_xp() or amount <= 0.0:
		return
	xp += amount
	if vet_rank == 0 and xp >= GameData.VETERAN_XP:
		vet_rank = 1
		var new_max: float = round(base_max_hp * 1.25)
		var bonus: float = maxf(0.0, new_max - max_hp)
		max_hp = new_max
		hp = minf(max_hp, hp + bonus)
		if world_ref != null and world_ref.fx != null:
			world_ref.fx.spawn_popup(position + Vector2(0, -14), tr("ENTITY_VETERAN"), Color(1.0, 0.88, 0.25))
		queue_redraw()
	if vet_rank == 1 and xp >= 1000.0:
		vet_rank = 2
		var new_max2: float = round(base_max_hp * 1.55)
		var bonus2: float = maxf(0.0, new_max2 - max_hp)
		max_hp = new_max2
		hp = minf(max_hp, hp + bonus2)
		_wake_process()
		if world_ref != null and world_ref.fx != null:
			world_ref.fx.spawn_popup(position + Vector2(0, -18), tr("ENTITY_ELITE"), Color(1.0, 0.95, 0.40))
		if team == GameData.Team.PLAYER:
			AudioSynth.play("ready", -2.0)
			AudioSynth.play_eva("unit_promoted")
		queue_redraw()

func take_damage(amount: float, damage_type: String, attacker_team: int, attacker_ref: EntityBase = null) -> void:
	if not is_alive:
		return
	if attacker_team != team and world_ref.allied(team, attacker_team):
		return
	if iron_curtain_timer > 0.0:
		_hit_flash = 0.08
		_wake_process()
		queue_redraw()
		return
	var mult: float = GameData.get_damage_multiplier(damage_type, armor_type)
	var final_dmg: float = maxf(1.0, amount * mult) if mult > 0.0 else 0.0
	if final_dmg <= 0.0:
		return
	last_attacker = attacker_ref
	hp -= final_dmg
	_hit_flash = 0.12
	_wake_process()
	if team == GameData.Team.PLAYER and world_ref != null and not world_ref.allied(team, attacker_team):
		if is_unit() and is_instance_valid(attacker_ref) and position != attacker_ref.position:
			_hit_direction = Vector2.from_angle(snappedf(position.angle_to_point(attacker_ref.position), PI / 4.0))
			_direction_left = 0.55
		world_ref.notify_under_attack(self, attacker_ref)
	queue_redraw()
	if hp <= 0.0:
		_destroy(attacker_team)

func _destroy(attacker_team: int) -> void:
	hp = 0.0
	is_alive = false
	_on_destroyed(attacker_team)
	died.emit(self, attacker_team)

static func elite_healing(maximum: float, delta: float) -> float:
	return maxf(5.0, maximum * 0.02) * delta

func heal(amount: float) -> void:
	if not is_alive:
		return
	hp = minf(max_hp, hp + amount)
	queue_redraw()

func set_selected(val: bool) -> void:
	if selected != val:
		selected = val
		queue_redraw()

func get_hp_ratio() -> float:
	if max_hp <= 0.0:
		return 0.0
	return clampf(hp / max_hp, 0.0, 1.0)

func _process(delta: float) -> void:
	var active := false
	if is_alive and not demolition.is_empty():
		_tick_charge(delta)
		active = active or not demolition.is_empty()
	if iron_curtain_timer > 0.0:
		iron_curtain_timer = maxf(0.0, iron_curtain_timer - delta)
		queue_redraw()
		active = active or iron_curtain_timer > 0.0
	if chrono_slow_timer > 0.0:
		chrono_slow_timer = maxf(0.0, chrono_slow_timer - delta)
		if chrono_slow_timer == 0.0:
			chrono_primed = false
			queue_redraw()
		else:
			active = true
	if is_alive and vet_rank >= 2 and hp < max_hp:
		heal(elite_healing(max_hp, delta))
		active = active or hp < max_hp
	if _hit_flash > 0.0:
		_hit_flash = maxf(0.0, _hit_flash - delta)
		modulate = Color(1.45, 1.25, 1.25) if _hit_flash > 0.0 else Color.WHITE
		active = active or _hit_flash > 0.0
	if _direction_left > 0.0:
		_direction_left = maxf(0.0, _direction_left - delta)
		if _direction_left == 0.0: queue_redraw()
		else: active = true
	if not active and is_unit():
		set_process(false)

func _on_destroyed(_attacker_team: int) -> void:
	pass

# Trace the visible lower silhouette, including atlas frames and construction crops.
func _draw_contact(sprite: Sprite2D, shift: Vector2, tint: Color) -> void:
	var rect := sprite.get_rect()
	var source := sprite.region_rect if sprite.region_enabled else Rect2(Vector2(sprite.frame_coords) * rect.size, rect.size)
	var cut := source.size.y * 0.5
	source.position.y += cut
	source.size.y -= cut
	rect.position.y += cut
	rect.size.y -= cut
	var pose := sprite.transform.translated(shift)
	if sprite.flip_h: pose.x = -pose.x
	draw_set_transform_matrix(pose)
	draw_texture_rect_region(sprite.texture, rect, source, tint)
	draw_set_transform(Vector2.ZERO)

func _draw_flag(half_height: float, color: Color) -> void:
	var flag := Rect2(-3.5, -half_height - 11, 7, 2)
	draw_rect(flag.grow(1), Color("11151c"))
	draw_rect(flag, color)

func needs_health_bar() -> bool:
	return vet_rank > 0 or get_hp_ratio() < (0.75 if self is Unit and (self as Unit).is_air else 0.999)

func selection_color() -> Color:
	if team == GameData.Team.PLAYER: return Color(0.25, 1.0, 0.35)
	if team == GameData.Team.NEUTRAL: return Color.LIGHT_GRAY
	if world_ref.allied(team, GameData.Team.PLAYER): return Color.SKY_BLUE
	return Color(1.0, 0.30, 0.25)

func _draw_selection_and_hp(half_size: Vector2, bar_width: float) -> void:
	if not demolition.is_empty():
		var center := Vector2(half_size.x + 4.0, -half_size.y)
		var remaining: float = demolition.left / GameData.UNITS.demolition.weapon.fuse
		draw_circle(center, 6.0, Color("29191b"))
		draw_arc(center, 5.0, -PI / 2, TAU * remaining - PI / 2, 22, Color("ff713d"), 2.0)
		draw_circle(center, 1.5, Color.WHITE)
	if _direction_left > 0.0 and team == GameData.Team.PLAYER:
		var tip := _hit_direction * (maxf(half_size.x, half_size.y) + 17.0)
		var arm := _hit_direction.orthogonal() * 5.0
		var base := tip - _hit_direction * 6.0
		var arrow := PackedVector2Array([base - arm, tip, base + arm])
		draw_polyline(arrow, Color("421914"), 4.0)
		draw_polyline(arrow, Color("ff754a"), 2.0)
	var highlighted: bool = selected or world_ref.tactical_overlay.marked_enemies.has(self)
	var show_hp: bool = highlighted or needs_health_bar()
	if team != GameData.Team.NEUTRAL and not show_hp: _draw_flag(half_size.y, get_team_color())
	if highlighted:
		var col := selection_color()
		var mobile := is_unit()
		var extent := half_size if mobile else half_size + Vector2(2, 2)
		var arm := clampf(minf(half_size.x, half_size.y) * 0.45, 4.0, 9.0 if mobile else 12.0)
		var tip := Vector2(arm, arm / RTSCamera.DEPTH if mobile else arm)
		for sign_xy: Vector2 in _CORNERS:
			var corner := extent * sign_xy
			var horizontal := corner - Vector2(tip.x * sign_xy.x, 0)
			var vertical := corner - Vector2(0, tip.y * sign_xy.y)
			if mobile:
				var bracket := PackedVector2Array([horizontal, corner, vertical])
				draw_polyline(bracket, Color("061510ce"), 3.0)
				draw_polyline(bracket, col, 1.5)
			else:
				draw_line(corner, horizontal, col, 2.0)
				draw_line(corner, vertical, col, 2.0)

	if show_hp and not is_unit():
		draw_health(self, Vector2(0, -half_size.y - 8.0), maxf(20.0, bar_width), highlighted)

	if iron_curtain_timer > 0.0:
		var pulse: float = 0.55 + 0.35 * sin(Time.get_ticks_msec() * 0.015)
		draw_rect(Rect2(-half_size - Vector2(2, 2), half_size * 2.0 + Vector2(4, 4)), Color(0.75, 0.12, 0.16, pulse * 0.45), true)
		draw_rect(Rect2(-half_size - Vector2(2, 2), half_size * 2.0 + Vector2(4, 4)), Color(1.0, 0.35, 0.25, pulse), false, 2.0)
		var bar := Vector2(-half_size.x, half_size.y + 6.0)
		draw_line(bar, bar + Vector2.RIGHT * half_size.x * 2, Color("321919"), 4.0)
		draw_line(bar, bar + Vector2.RIGHT * half_size.x * 2 * iron_curtain_timer / 14.0, Color("ff6445") if iron_curtain_timer > 3 else Color("ffce73"), 2.5)

	if capacity > 0 and (selected or not passengers.is_empty()):
		var step: float = minf(6.5, (half_size.x * 1.8) / float(maxi(1, capacity)))
		var start_x: float = -float(capacity - 1) * step * 0.5
		var py: float = half_size.y + 4.5
		for i in range(capacity):
			var pip_pos := Vector2(start_x + float(i) * step, py)
			var filled: bool = i < passengers.size()
			draw_rect(Rect2(pip_pos - Vector2(2.0, 2.0), Vector2(4.0, 4.0)), Color(0.18, 0.96, 0.55) if filled else Color(0.22, 0.30, 0.38, 0.75), filled)

func rank_scale() -> float:
	return clampf((self as Unit)._visual_width / 54.0, 0.56, 1.0) if is_unit() else 1.0

func rank_width() -> float:
	return (16.0 if vet_rank == 1 else 38.0) * rank_scale()

func draw_health(layer: Node2D, anchor: Vector2, bw: float, highlighted: bool) -> void:
	var ratio := get_hp_ratio()
	var bx := anchor.x - bw * 0.5
	var by := anchor.y
	var bh := 2.5 if is_unit() else 4.0
	layer.draw_rect(Rect2(bx - 1.0, by - 1.0, bw + 2.0, bh + 2.0), Color(0.05, 0.06, 0.08, 0.85))
	if team != GameData.Team.NEUTRAL:
		layer.draw_rect(Rect2(bx - 4.0, by - 1.0, 3, bh + 2.0), get_team_color())
	var hp_col := Color(0.22, 0.92, 0.30)
	if ratio < 0.30:
		hp_col = Color(0.96, 0.22, 0.18)
	elif ratio < 0.60:
		hp_col = Color(0.98, 0.78, 0.16)
	layer.draw_rect(Rect2(bx, by, bw * ratio, bh), hp_col)
	if (highlighted and bw >= 20.0) or bw >= 32.0:
		var segments := clampi(roundi(bw / 6.0), 2, 12)
		for i in range(1, segments):
			layer.draw_rect(Rect2(bx + roundf(bw * i / segments), by, 1, bh), Color(0, 0, 0, 0.55))

	if vet_rank > 0:
		var factor := rank_scale()
		var center := anchor - Vector2(0, (2.0 + 7.0 * factor) / RTSCamera.DEPTH)
		var size := Vector2(rank_width(), 14.0 * factor / RTSCamera.DEPTH)
		var plate := Rect2(center - size * 0.5, size)
		layer.draw_rect(plate.grow(1.0), Color("090d14"))
		layer.draw_rect(plate, Color("132a46") if vet_rank == 1 else Color("831f19"))
		layer.draw_rect(plate, Color("ffcf48"), false, 1.0)
		var star := Transform2D(0.0, Vector2(1.1, 1.1 / RTSCamera.DEPTH) * factor, 0.0, center + Vector2.DOWN * 0.5)
		if vet_rank >= 2: star.origin.x -= 11.0 * factor
		for i in (1 if vet_rank == 1 else 3):
			layer.draw_colored_polygon(star * _STAR_OFFSETS, Color("ffea68"))
			star.origin.x += 11.0 * factor
