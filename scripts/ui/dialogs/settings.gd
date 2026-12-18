extends AcceptDialog

var waiting: Button
var draft := Profile.bindings.duplicate()
var hint := Label.new()

func _ready() -> void:
	title = "画面与指令设置"
	ok_button_text = "应用设置"
	add_cancel_button("取消")
	UITheme.style_primary_cta(get_ok_button())
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	add_child(box)
	var size_box := OptionButton.new()
	for resolution in Profile.SIZES:
		size_box.add_item("窗口分辨率    %d × %d" % [resolution.x, resolution.y])
	size_box.select(Profile.option("size", 1))
	box.add_child(size_box)
	var fullscreen := CheckButton.new()
	fullscreen.text = "全屏显示"
	fullscreen.button_pressed = Profile.option("fullscreen", false)
	fullscreen.toggled.connect(func(on): size_box.disabled = on)
	size_box.disabled = fullscreen.button_pressed
	box.add_child(fullscreen)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 7)
	box.add_child(grid)
	var commands := ButtonGroup.new()
	for action in Profile.COMMANDS:
		var button := Button.new()
		button.set_meta("action", action)
		button.custom_minimum_size = Vector2(178, 40)
		button.text = Profile.COMMANDS[action] + "    " + Profile.key_name(action)
		button.focus_mode = Control.FOCUS_NONE
		button.toggle_mode = true
		button.button_group = commands
		button.pressed.connect(func():
			waiting = button
			hint.text = "请按新键 · " + Profile.COMMANDS[action]
		)
		grid.add_child(button)
	hint.text = "点击指令后按字母键或空格键"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_color_override("font_color", Color("ffce80"))
	box.add_child(hint)
	confirmed.connect(func():
		Profile.bindings = draft
		Profile.config.set_value("options", "keys", draft)
		Profile.config.set_value("options", "size", size_box.selected)
		Profile.config.set_value("options", "fullscreen", fullscreen.button_pressed)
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
	if key != KEY_SPACE and (key < KEY_A or key > KEY_Z):
		return
	get_viewport().set_input_as_handled()
	var action: int = waiting.get_meta("action")
	for other in Profile.COMMANDS:
		if other != action and draft.get(other, other) == key:
			hint.text = "该键已用于" + Profile.COMMANDS[other] + "，请重新按键"
			return
	draft[action] = key
	waiting.text = Profile.COMMANDS[action] + "    " + OS.get_keycode_string(key)
	waiting.button_pressed = false
	hint.text = "点击应用设置以保存"
	waiting = null
