class_name MainController
extends Control
## Root game controller managing transitions between Skirmish Lobby and active BattleWorld.

const BattleWorldScene := preload("res://scenes/world/battle_world.tscn")
const BattleHUDScene := preload("res://scenes/ui/battle_hud.tscn")
const LobbyScreenScene := preload("res://scenes/ui/lobby_screen.tscn")

var _world_viewport_catcher: Control
var _battle_world: BattleWorld
var _battle_hud: BattleHUD
var _lobby_screen: LobbyScreen
var _ui_layer: CanvasLayer
var _last_cursor_pos: Vector2 = Vector2.INF
var _last_cursor_mode: int = -1
var _cursor_accum: float = 0.0

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	theme = UITheme.create_theme()

	_battle_world = BattleWorldScene.instantiate()
	_battle_world.visible = false
	_battle_world.process_mode = Node.PROCESS_MODE_DISABLED
	add_child(_battle_world)

	_ui_layer = CanvasLayer.new()
	_ui_layer.layer = 10
	add_child(_ui_layer)

	# Fullscreen catcher placed underneath HUD panels so UI clicks never leak to world box-select
	_world_viewport_catcher = Control.new()
	_world_viewport_catcher.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world_viewport_catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	_world_viewport_catcher.gui_input.connect(_on_world_gui_input)
	_world_viewport_catcher.visible = false
	_ui_layer.add_child(_world_viewport_catcher)

	_battle_hud = BattleHUDScene.instantiate()
	_battle_hud.theme = theme
	_battle_hud.process_mode = Node.PROCESS_MODE_ALWAYS
	_battle_hud.visible = false
	_battle_hud.return_to_lobby_requested.connect(_show_lobby)
	_battle_hud.restart_match_requested.connect(_restart_match)
	_ui_layer.add_child(_battle_hud)

	_lobby_screen = LobbyScreenScene.instantiate()
	_lobby_screen.theme = theme
	_lobby_screen.start_game_requested.connect(_start_match)
	_lobby_screen.load_save_requested.connect(_load_saved_match)
	_ui_layer.add_child(_lobby_screen)

func _process(delta: float) -> void:
	if _battle_world.visible and get_viewport().gui_get_hovered_control() == _world_viewport_catcher:
		var mpos := _battle_world.get_global_mouse_position()
		var cmode := _battle_world.cursor_mode
		_cursor_accum += delta
		if cmode != _last_cursor_mode or mpos.distance_squared_to(_last_cursor_pos) >= 1.0 or _cursor_accum >= 0.12:
			_last_cursor_pos = mpos
			_last_cursor_mode = cmode
			_cursor_accum = 0.0
			_world_viewport_catcher.mouse_default_cursor_shape = _battle_world.battlefield_cursor(mpos)

func _on_world_gui_input(event: InputEvent) -> void:
	if _battle_world != null and _battle_world.visible:
		_battle_world.handle_world_input(event)

func _unhandled_key_input(event: InputEvent) -> void:
	if _battle_world != null and _battle_world.visible:
		_battle_world.handle_world_input(event)

func _start_match(config: Dictionary) -> void:
	get_tree().paused = false
	Engine.time_scale = 1.0
	_lobby_screen.visible = false
	_lobby_screen.set_backdrop_active(false)
	_battle_world.visible = true
	_battle_world.process_mode = Node.PROCESS_MODE_PAUSABLE
	_world_viewport_catcher.visible = true
	_battle_hud.visible = true
	_battle_world.start_match(config)
	_battle_hud.bind_world(_battle_world)
	SpriteAtlas.release_source_sheets()
	if config.get("mobile_start", false):
		_battle_world.status_message.emit("选中基地车，再点车身或按部署键展开建造厂", Color.SKY_BLUE)
	AudioSynth.start_battle_bgm(_battle_world.get_team_faction(GameData.Team.PLAYER))

func _restart_match() -> void:
	_start_match(_battle_world.match_config)

func _load_saved_match(path: String) -> void:
	get_tree().paused = false
	Engine.time_scale = 1.0
	_lobby_screen.visible = false
	_lobby_screen.set_backdrop_active(false)
	_battle_world.visible = true
	_battle_world.process_mode = Node.PROCESS_MODE_PAUSABLE
	_world_viewport_catcher.visible = true
	_battle_hud.visible = true
	if _battle_world.load_match(path):
		_battle_hud.bind_world(_battle_world)
		SpriteAtlas.release_source_sheets()
		AudioSynth.start_battle_bgm(_battle_world.get_team_faction(GameData.Team.PLAYER))
	else:
		_show_lobby()
		var error := AcceptDialog.new()
		error.dialog_text = _battle_world.load_error
		_lobby_screen.add_child(error)
		error.visibility_changed.connect(func():
			if not error.visible: error.queue_free()
		)
		error.popup_centered()

func _show_lobby() -> void:
	get_tree().paused = false
	Engine.time_scale = 1.0
	AudioSynth.stop_bgm()
	_battle_world.visible = false
	_battle_world.process_mode = Node.PROCESS_MODE_DISABLED
	_battle_world._clear_world()
	_world_viewport_catcher.visible = false
	_battle_hud.visible = false
	SpriteAtlas.trim_match_caches()
	_lobby_screen.set_backdrop_active(true)
	_lobby_screen.visible = true
	_lobby_screen.refresh_save_button()
	_lobby_screen._refresh_selection_states()
