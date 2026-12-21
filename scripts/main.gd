class_name MainController
extends Control
## Root game controller managing transitions between Skirmish Lobby and active BattleWorld.

const BattleWorldScene := preload("res://scenes/world/battle_world.tscn")
const BattleHUDScene := preload("res://scenes/ui/battle_hud.tscn")
const LobbyScreenScene := preload("res://scenes/ui/lobby_screen.tscn")

class BattlefieldInput extends Control:
	const Cursors := preload("res://scripts/ui/battle_cursors.gd")
	var world: BattleWorld
	var _wrench: Texture2D
	var _pixel: Vector2
	var _camera_transform: Transform2D
	var _mode := -1
	var _refresh_left := 0.0

	func _init(battle: BattleWorld) -> void:
		world = battle

	func _gui_input(event: InputEvent) -> void:
		world.handle_world_input(event)
		if event is InputEventMouseButton:
			_pixel = event.position
			_refresh_left = 0.0

	func _ready() -> void:
		Input.set_custom_mouse_cursor(Cursors.base, Input.CURSOR_CAN_DROP, Vector2(16, 14))

	func _exit_tree() -> void:
		Input.set_custom_mouse_cursor(null, Input.CURSOR_CAN_DROP)
		Input.set_custom_mouse_cursor(null, Input.CURSOR_HELP)

	func _get_tooltip(at_position: Vector2) -> String:
		var map := world.battle_map
		var cell := map.world_to_cell(world.get_canvas_transform().affine_inverse() * at_position)
		if not map.in_bounds(cell) or not world.fog_of_war.is_cell_explored(cell): return ""
		return BattleMap.TERRAIN_HINTS.get(map.get_tile(cell), "")

	func _get_cursor_shape(at_position: Vector2) -> int:
		_pixel = at_position
		_camera_transform = world.get_canvas_transform()
		_mode = world.cursor_mode
		_refresh_left = 0.05
		var shape := world.battlefield_cursor(_camera_transform.affine_inverse() * at_position)
		if _mode != BattleWorld.CursorMode.REPAIR: return shape
		var tool := Cursors.blocked_wrench if shape == CURSOR_FORBIDDEN else Cursors.wrench
		if tool != _wrench:
			_wrench = tool
			Input.set_custom_mouse_cursor(tool, Input.CURSOR_HELP, Vector2(8, 7))
		return CURSOR_HELP

	func _process(delta: float) -> void:
		if not visible or get_viewport().gui_get_hovered_control() != self: return
		# The target can move under a stationary pointer.
		_refresh_left -= delta
		if _refresh_left <= 0 or _mode != world.cursor_mode or _camera_transform != world.get_canvas_transform():
			DisplayServer.cursor_set_shape(get_cursor_shape(_pixel) as DisplayServer.CursorShape)

var _world_viewport_catcher: BattlefieldInput
var _battle_world: BattleWorld
var _battle_hud: BattleHUD
var _lobby_screen: LobbyScreen
var _ui_layer: CanvasLayer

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
	_world_viewport_catcher = BattlefieldInput.new(_battle_world)
	_world_viewport_catcher.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world_viewport_catcher.mouse_filter = Control.MOUSE_FILTER_STOP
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
		_battle_world.status_message.emit(tr("GAME_DEPLOY_HINT"), Color.SKY_BLUE)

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
