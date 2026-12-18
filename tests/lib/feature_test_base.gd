extends Node

var failures := 0
var main: MainController
var w: BattleWorld
var hud: BattleHUD

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)
	else:
		print("[PASS] ", label)

func _ready() -> void:
	call_deferred("run")

func run() -> void:
	if not OS.get_user_data_dir().replace("\\", "/").contains("/.godot/test-profile/"):
		printerr("Use the isolated test profile in tests/verify_features.ps1")
		get_tree().quit(2)
		return
	if DisplayServer.get_name() == "headless":
		get_window().size = get_window().content_scale_size
	AudioSynth.set_muted(true)
	Profile.config.clear()
	Profile.bindings.clear()
	main = preload("res://scenes/main.tscn").instantiate()
	add_child(main)
	w = main._battle_world
	hud = main._battle_hud
	await get_tree().process_frame
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		await run_suite()
	elif args[0].begins_with("verify_") and has_method(args[0]):
		await call(args[0])
	else:
		check(false, "Unknown feature case: " + args[0])
	main.queue_free()
	await get_tree().process_frame
	print("Feature failures: ", failures)
	get_tree().quit(int(failures > 0))

func run_suite() -> void:
	pass

func controls_fit(root: Control) -> bool:
	for button in root.find_children("*", "BaseButton", true, false):
		if not button.is_visible_in_tree() or button.get_viewport() != root.get_viewport(): continue
		if button.find_parent("*ScrollContainer*") != null: continue
		if not root.get_viewport_rect().encloses(button.get_global_rect()):
			print(button.get_path(), " ", button.get_global_rect(), " outside ", root.get_viewport_rect())
			return false
	return true

func mouse_order(pos: Vector2, button := MOUSE_BUTTON_LEFT, drag := Vector2.ZERO, shift := false, ctrl := false) -> void:
	mouse_at_pixel(w.get_canvas_transform() * pos, button, drag, shift, ctrl)

func mouse_at_pixel(pixel: Vector2, button := MOUSE_BUTTON_LEFT, drag := Vector2.ZERO, shift := false, ctrl := false) -> void:
	var mb := InputEventMouseButton.new()
	mb.position = pixel
	mb.button_index = button
	mb.shift_pressed = shift
	mb.ctrl_pressed = ctrl
	mb.pressed = true
	mb.button_mask = 1 << (button - 1)
	get_viewport().push_input(mb, true)
	if drag != Vector2.ZERO:
		var motion := InputEventMouseMotion.new()
		motion.relative = drag
		motion.position = mb.position + drag
		motion.button_mask = mb.button_mask
		get_viewport().push_input(motion, true)
	mb.position += drag
	mb.pressed = false
	mb.button_mask = 0
	get_viewport().push_input(mb, true)

func press_key(code: Key, ctrl := false, shift := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	for down in [true, false]:
		event.pressed = down
		get_viewport().push_input(event, true)

func _select(option: OptionButton, index: int) -> void:
	option.select(index)
	option.item_selected.emit(index)

func _set_opponents(lobby: LobbyScreen, count: int) -> void:
	var button: Button = lobby._setup.find_children("*", "Button", true, false).filter(func(b): return b.text == str(count) and not b is OptionButton)[0]
	button.button_pressed = true
	button.pressed.emit()
