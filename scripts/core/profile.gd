extends Node

const FILE := "user://commander.cfg"
const SIZES := [Vector2i(1280, 720), Vector2i(1600, 900), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const COMMANDS := {KEY_A: "CMD_ATTACK_MOVE", KEY_S: "CMD_STOP", KEY_D: "CMD_DEPLOY", KEY_G: "CMD_GUARD", KEY_H: "CMD_HOME", KEY_SPACE: "CMD_ALERT",
	KEY_Q: "CMD_BUILDINGS", KEY_W: "CMD_DEFENSE", KEY_E: "CMD_INFANTRY", KEY_R: "CMD_VEHICLES", KEY_P: "CMD_PATROL", KEY_F: "CMD_FOLLOW", KEY_V: "CMD_FORMATION", KEY_C: "CMD_FORCE_FIRE", KEY_X: "CMD_SCATTER", KEY_B: "CMD_ARMY", KEY_N: "CMD_HARVESTER",
	KEY_Z: "CMD_AGGRESSIVE", KEY_J: "CMD_SILENT", KEY_U: "CMD_INJURED",
	KEY_T: "CMD_SAME_TYPE", KEY_K: "CMD_REPAIR", KEY_L: "CMD_SELL", KEY_I: "CMD_IDLE",
	KEY_M: "CMD_TRACK", KEY_F4: "CMD_FACTORY", KEY_Y: "CMD_DAMAGE",
	KEY_F1: "CMD_BATCH_1", KEY_F2: "CMD_BATCH_2", KEY_F3: "CMD_BATCH_3"}
var config := ConfigFile.new()
var bindings: Dictionary = {}

func _ready() -> void:
	if FileAccess.file_exists(FILE):
		config.load(FILE)
	bindings = option("keys", {})
	# An older custom binding may already use a new command's default key.
	for action in [KEY_M, KEY_Y, KEY_F4]:
		if bindings.has(action) or not bindings.values().has(action): continue
		var free_key: int = bindings.find_key(action)
		while bindings.values().has(free_key): free_key = bindings.find_key(free_key)
		bindings[action] = free_key
	if config.has_section_key("options", "volume"):
		var volume: float = config.get_value("options", "volume")
		config.set_value("options", "sfx_volume", volume)
		config.set_value("options", "music_volume", volume)
		config.erase_section_key("options", "volume")
	if not config.has_section_key("options", "eva_volume"):
		config.set_value("options", "eva_volume", channel_volume("sfx"))
		config.set_value("options", "eva", option("sfx", true))
	apply_audio()
	AudioSynth.set_muted(option("mute", false))
	if config.has_section_key("options", "size"):
		apply_display()

func channel_volume(channel: String) -> float:
	return option(channel + "_volume", 0.75)

func apply_audio() -> void:
	AudioSynth.set_channel_volumes(
		channel_volume("sfx") if option("sfx", true) else 0.0,
		channel_volume("music") if option("music", true) else 0.0,
		channel_volume("eva") if option("eva", true) else 0.0)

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
