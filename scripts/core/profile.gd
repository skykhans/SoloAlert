extends Node

const FILE := "user://commander.cfg"
const SIZES := [Vector2i(1280, 720), Vector2i(1600, 900), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const COMMANDS := {KEY_A: "强攻", KEY_S: "停止", KEY_D: "部署", KEY_G: "警戒", KEY_H: "基地", KEY_SPACE: "警报",
	KEY_Q: "建筑", KEY_W: "防御", KEY_E: "步兵", KEY_R: "载具", KEY_P: "巡逻", KEY_F: "跟随", KEY_V: "队形", KEY_C: "强火", KEY_X: "散开", KEY_B: "全军", KEY_N: "矿车"}
var config := ConfigFile.new()
var bindings: Dictionary = {}

func _ready() -> void:
	if FileAccess.file_exists(FILE):
		config.load(FILE)
	bindings = option("keys", {})
	AudioSynth.bgm_enabled = option("music", true)
	AudioSynth.set_volume_linear(option("volume", 0.75))
	AudioSynth.set_muted(option("mute", AudioSynth.muted))
	if config.has_section_key("options", "size"):
		apply_display()

func option(key: String, default_value: Variant) -> Variant:
	return config.get_value("options", key, default_value)

func put(key: String, value: Variant) -> void:
	config.set_value("options", key, value)
	config.save(FILE)

func command(key: int) -> int:
	for action in COMMANDS:
		if bindings.get(action, action) == key:
			return action
	return 0 if COMMANDS.has(key) else key

func key_name(action: int) -> String:
	return OS.get_keycode_string(bindings.get(action, action))

func apply_display() -> void:
	var win := get_window()
	if option("fullscreen", false):
		win.mode = Window.MODE_FULLSCREEN
	else:
		win.mode = Window.MODE_WINDOWED
		win.size = SIZES[option("size", 1)]
		win.move_to_center()

func record(id: String, difficulty: String, seconds: int) -> void:
	var best: Dictionary = config.get_value("campaign", id, {})
	best[difficulty] = mini(best.get(difficulty, seconds), seconds)
	config.set_value("campaign", id, best)
	config.save(FILE)

func campaign_config(id: String, difficulty: String) -> Dictionary:
	for mission in GameData.CAMPAIGNS:
		if mission.id == id:
			return {"mode": "campaign", "mission_id": id, "player_faction": mission.faction,
				"enemy_faction": mission.enemy_faction, "map_id": mission.map_id, "ai_difficulty": difficulty,
				"starting_credits": mission.credits, "fog_enabled": true, "seed": 2026}
	return {}
