extends AcceptDialog

var waiting: Button
var draft := Profile.bindings.duplicate()
var hint := Label.new()

func _ready() -> void:
	title = tr("SETTINGS_TITLE")
	ok_button_text = tr("SETTINGS_APPLY")
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_cancel_button(tr("SAVE_CANCEL"))
	UITheme.style_primary_cta(get_ok_button())
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	add_child(box)
	var size_box := OptionButton.new()
	for resolution in Profile.SIZES:
		size_box.add_item(tr("SETTINGS_RESOLUTION") % [resolution.x, resolution.y])
	size_box.select(Profile.option("size", 1))
	var display := HBoxContainer.new()
	box.add_child(display)
	display.add_child(size_box)
	var weather := OptionButton.new()
	for key in ["SETTINGS_WEATHER_CLEAR", "SETTINGS_WEATHER_DUSK", "SETTINGS_WEATHER_NIGHT", "SETTINGS_WEATHER_RAIN", "SETTINGS_WEATHER_SNOW", "SETTINGS_WEATHER_SAND"]:
		weather.add_item(tr("SETTINGS_ATMOSPHERE") % tr(key))
	weather.select(Profile.option("weather", 0))
	display.add_child(weather)
	var fullscreen := CheckButton.new()
	fullscreen.text = tr("SETTINGS_FULLSCREEN")
	fullscreen.button_pressed = Profile.option("fullscreen", false)
	fullscreen.toggled.connect(func(on): size_box.disabled = on)
	size_box.disabled = fullscreen.button_pressed
	box.add_child(fullscreen)
	var smooth_cam := CheckButton.new()
	smooth_cam.text = tr("SETTINGS_SMOOTH_CAMERA")
	smooth_cam.button_pressed = Profile.option("smooth_camera", false)
	box.add_child(smooth_cam)
	var right_click := CheckButton.new()
	right_click.text = tr("SETTINGS_RIGHT_CLICK_ORDERS")
	right_click.button_pressed = Profile.option("right_click_orders", false)
	box.add_child(right_click)
	var tuning := HBoxContainer.new()
	box.add_child(tuning)
	var scales := {}
	for key in ["pan_speed", "shake_scale", "retreat_hp"]:
		var label := Label.new()
		label.text = tr(key.to_upper())
		tuning.add_child(label)
		var step := SpinBox.new()
		step.min_value = 0 if key in ["shake_scale", "retreat_hp"] else 50
		step.max_value = 60 if key == "retreat_hp" else 200
		step.step = 10
		step.suffix = "%"
		step.value = roundf(100 * float(Profile.option(key, 0.0 if key == "retreat_hp" else 1.0)))
		tuning.add_child(step)
		scales[key] = step
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 3)
	box.add_child(grid)
	var commands := ButtonGroup.new()
	var key_buttons: Array[Button] = []
	for action in Profile.COMMANDS:
		var button := Button.new()
		button.set_meta("action", action)
		button.custom_minimum_size = Vector2(178, 34)
		button.text = tr(Profile.COMMANDS[action]) + "    " + Profile.key_name(action)
		button.focus_mode = Control.FOCUS_NONE
		button.toggle_mode = true
		button.button_group = commands
		button.pressed.connect(func():
			waiting = button
			hint.text = tr("SETTINGS_KEY_PROMPT") + tr(Profile.COMMANDS[action])
		)
		grid.add_child(button)
		key_buttons.append(button)
	var reset_btn := Button.new()
	reset_btn.text = tr("SETTINGS_RESET_KEYS")
	reset_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
	reset_btn.focus_mode = Control.FOCUS_NONE
	reset_btn.pressed.connect(func():
		draft.clear()
		if waiting != null:
			waiting.button_pressed = false
			waiting = null
		for btn in key_buttons:
			var act: int = btn.get_meta("action")
			btn.text = tr(Profile.COMMANDS[act]) + "    " + OS.get_keycode_string(act)
		hint.text = tr("SETTINGS_RESET_HINT")
	)
	box.add_child(reset_btn)
	hint.text = tr("SETTINGS_KEY_HINT")
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_color_override("font_color", Color("ffce80"))
	box.add_child(hint)
	confirmed.connect(func():
		for key in scales: Profile.config.set_value("options", key, scales[key].value / 100.0)
		Profile.bindings = draft
		Profile.config.set_value("options", "keys", draft)
		Profile.config.set_value("options", "weather", weather.selected)
		Profile.config.set_value("options", "size", size_box.selected)
		Profile.config.set_value("options", "fullscreen", fullscreen.button_pressed)
		Profile.config.set_value("options", "smooth_camera", smooth_cam.button_pressed)
		Profile.config.set_value("options", "right_click_orders", right_click.button_pressed)
		Profile.config.save(Profile.FILE)
		Profile.apply_display()
	)
	visibility_changed.connect(func():
		if not visible:
			queue_free()
	)

func _input(event: InputEvent) -> void:
	if waiting == null or not event is InputEventKey or not event.pressed or event.echo:
		return
	var key: int = event.keycode
	if key != KEY_SPACE and (key < KEY_A or key > KEY_Z) and (key < KEY_F1 or key > KEY_F6):
		return
	get_viewport().set_input_as_handled()
	var action: int = waiting.get_meta("action")
	for other in Profile.COMMANDS:
		if other != action and draft.get(other, other) == key:
			hint.text = tr("SETTINGS_CONFLICT_START") + tr(Profile.COMMANDS[other]) + tr("SETTINGS_CONFLICT_END")
			return
	draft[action] = key
	waiting.text = tr(Profile.COMMANDS[action]) + "    " + OS.get_keycode_string(key)
	waiting.button_pressed = false
	hint.text = tr("SETTINGS_SAVE_HINT")
	waiting = null
