extends RefCounted

# Keep the visual theme indices shared with FXRenderer and the display settings.
enum { CLEAR, DUSK, NIGHT, RAIN, SNOW, SAND, FOG }
const FRONTS := [RAIN, SAND, SNOW, NIGHT, FOG]
const REPORTS := ["WEATHER_CLEAR", "", "WEATHER_NIGHT", "WEATHER_RAIN", "WEATHER_SNOW", "WEATHER_SAND", "WEATHER_FOG"]

var enabled := false
var kind := CLEAR
var radar := {}

func configure(world: BattleWorld) -> void:
	enabled = world.rule_enabled("weather")
	radar.clear()
	kind = _front(world) if enabled else CLEAR

func _front(world: BattleWorld) -> int:
	var minute := floori(world.elapsed_time / 60.0)
	if minute % 2 == 0: return CLEAR
	return FRONTS[posmod(int(world.match_config.seed) + minute / 2, FRONTS.size())]

func update(world: BattleWorld) -> void:
	var next := _front(world)
	if next == kind: return
	kind = next
	world.status_message.emit(world.tr(REPORTS[kind]), Color.SKY_BLUE)

func sight(source: EntityBase, tiles: int) -> int:
	match kind:
		RAIN:
			if source is Unit and not source.is_air and not source._is_naval: return maxi(1, tiles - 2)
		SAND: return mini(tiles, 7)
		NIGHT:
			if source is Unit and (source.entity_id in GameData.UAVS or source.def_data.get("detect_spy", false)): return tiles
			if not radar.has(source.team): return maxi(1, tiles * 2 / 3)
		FOG: return mini(tiles, 4)
	return tiles
