extends RefCounted

static func _add_audio_row(parent: Container, channel: String, caption: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	parent.add_child(row)
	var toggle := CheckButton.new()
	toggle.text = caption
	if channel == "sfx": toggle.tooltip_text = parent.tr("MATCH_AUDIO_HINT")
	toggle.custom_minimum_size = Vector2(132, 36)
	toggle.button_pressed = Profile.option(channel, true)
	row.add_child(toggle)
	var slider := HSlider.new()
	slider.name = channel + "_volume"
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.max_value = 1.0
	slider.step = 0.05
	slider.value = Profile.channel_volume(channel)
	slider.editable = toggle.button_pressed
	row.add_child(slider)
	var level := Label.new()
	level.custom_minimum_size.x = 46
	level.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	level.text = "%d%%" % roundi(slider.value * 100)
	row.add_child(level)
	toggle.toggled.connect(func(enabled: bool):
		slider.editable = enabled
		Profile.put(channel, enabled)
		Profile.apply_audio()
		AudioSynth.play("click")
	)
	slider.value_changed.connect(func(value: float):
		level.text = "%d%%" % roundi(value * 100)
		Profile.put(channel + "_volume", value)
		Profile.apply_audio()
	)

static func build_pause_overlay(hud: BattleHUD) -> void:
	hud._pause_overlay = ColorRect.new()
	hud._pause_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud._pause_overlay.color = Color(0.02, 0.03, 0.05, 0.76)
	hud._pause_overlay.visible = false
	hud._pause_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	hud.add_child(hud._pause_overlay)

	var p_center := CenterContainer.new()
	p_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud._pause_overlay.add_child(p_center)

	var p_panel := PanelContainer.new()
	p_panel.custom_minimum_size.x = 440
	p_panel.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.FRAME))
	p_center.add_child(p_panel)

	var p_pad := MarginContainer.new()
	p_pad.add_theme_constant_override("margin_left", 24)
	p_pad.add_theme_constant_override("margin_right", 24)
	p_pad.add_theme_constant_override("margin_top", 20)
	p_pad.add_theme_constant_override("margin_bottom", 20)
	p_panel.add_child(p_pad)

	var pause_vbox := VBoxContainer.new()
	pause_vbox.add_theme_constant_override("separation", 8)
	p_pad.add_child(pause_vbox)

	var header := HBoxContainer.new()
	pause_vbox.add_child(header)
	var p_title := Label.new()
	p_title.text = hud.tr("MATCH_PAUSED")
	p_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p_title.add_theme_font_size_override("font_size", 22)
	p_title.add_theme_color_override("font_color", Color("ffe4ac"))
	header.add_child(p_title)
	var seed_link := LinkButton.new()
	seed_link.tooltip_text = hud.tr("SEED_COPY")
	seed_link.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(seed_link)
	seed_link.visibility_changed.connect(func():
		if seed_link.is_visible_in_tree():
			seed_link.text = "%s  %d" % [hud.tr("SEED_TITLE"), hud.world_ref.match_config.seed]
	)
	seed_link.pressed.connect(func():
		var value := int(hud.world_ref.match_config.seed)
		DisplayServer.clipboard_set(str(value))
		seed_link.text = "%s  %d" % [hud.tr("SEED_COPIED"), value]
	)

	var spd_lbl := Label.new()
	spd_lbl.text = hud.tr("MATCH_SPEED")
	pause_vbox.add_child(spd_lbl)

	var spd_row := HBoxContainer.new()
	spd_row.add_theme_constant_override("separation", 8)
	pause_vbox.add_child(spd_row)
	for sp_val in [1.0, 1.5, 2.0]:
		var sb := Button.new()
		sb.text = "%.1fx" % sp_val
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sb.toggle_mode = true
		var sv: float = sp_val
		sb.pressed.connect(func() -> void:
			hud._set_game_speed(sv)
			AudioSynth.play("click")
		)
		spd_row.add_child(sb)
		hud._pause_speed_btns[sp_val] = sb

	_add_audio_row(pause_vbox, "sfx", hud.tr("MATCH_SFX"))
	_add_audio_row(pause_vbox, "eva", hud.tr("MATCH_EVA"))
	hud._pause_edge_btn = CheckButton.new()
	hud._pause_edge_btn.text = hud.tr("MATCH_EDGE_SCROLL")
	hud._pause_edge_btn.custom_minimum_size.y = 36
	hud._pause_edge_btn.button_pressed = Profile.option("edge", true)
	hud._pause_edge_btn.toggled.connect(func(enabled: bool):
		hud.world_ref.camera.edge_scroll_enabled = enabled
		Profile.put("edge", enabled)
		AudioSynth.play("click")
	)
	var preferences := HBoxContainer.new()
	pause_vbox.add_child(preferences)
	preferences.add_child(hud._pause_edge_btn)
	var repair := OptionButton.new()
	repair.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for threshold in [0, 25, 50, 75]:
		repair.add_item(hud.tr("MATCH_AUTO_REPAIR") % threshold if threshold else hud.tr("MATCH_MANUAL_REPAIR"), threshold)
	repair.select(repair.get_item_index(Profile.option("repair_threshold", 0)))
	repair.item_selected.connect(func(index): Profile.put("repair_threshold", repair.get_item_id(index)))
	preferences.add_child(repair)

	var sl_row := HBoxContainer.new()
	sl_row.add_theme_constant_override("separation", 10)
	pause_vbox.add_child(sl_row)

	for saving in [true, false]:
		var button := Button.new()
		button.text = hud.tr("MATCH_SAVE") if saving else hud.tr("MENU_LOAD")
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, 34)
		button.pressed.connect(func():
			hud.world_ref.finish_autosave()
			preload("res://scripts/ui/dialogs/save_slots.gd").open(hud, saving, func(path):
				var ok := hud.world_ref.save_match(path) if saving else hud.world_ref.load_match(path)
				if ok:
					if not saving:
						hud.bind_world(hud.world_ref)
					hud._set_paused(false)
					AudioSynth.play("ready")
				else:
					hud._on_status_message(hud.tr("MATCH_SAVE_ERROR") if saving else hud.world_ref.load_error, Color.ORANGE_RED)
			)
		)
		sl_row.add_child(button)

	var settings_btn := Button.new()
	settings_btn.text = hud.tr("MENU_SETTINGS")
	settings_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_btn.custom_minimum_size = Vector2(0, 34)
	settings_btn.pressed.connect(func():
		var dialog := preload("res://scripts/ui/dialogs/settings.gd").new()
		dialog.confirmed.connect(hud._refresh_hud)
		UITheme.attach_dialog(hud, dialog)
		dialog.popup_centered()
		AudioSynth.play("click")
	)
	sl_row.add_child(settings_btn)
	var tech := Button.new()
	tech.text = hud.tr("TECH_TITLE")
	tech.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tech.pressed.connect(func():
		preload("res://scripts/ui/dialogs/tech_tree.gd").new().open(hud, hud.world_ref.team_state[0].country)
	)
	sl_row.add_child(tech)

	var resume_btn := Button.new()
	resume_btn.text = hud.tr("MATCH_RESUME")
	resume_btn.custom_minimum_size = Vector2(0, 40)
	UITheme.style_primary_cta(resume_btn)
	resume_btn.pressed.connect(func() -> void:
		hud._set_paused(false)
		AudioSynth.play("click")
	)
	pause_vbox.add_child(resume_btn)

	var p_act_row := HBoxContainer.new()
	p_act_row.add_theme_constant_override("separation", 10)
	pause_vbox.add_child(p_act_row)

	var p_restart := Button.new()
	p_restart.text = hud.tr("MATCH_RESTART")
	p_restart.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p_restart.custom_minimum_size = Vector2(0, 36)
	p_restart.pressed.connect(func() -> void:
		hud._set_paused(false)
		hud.restart_match_requested.emit()
	)
	p_act_row.add_child(p_restart)

	var p_lobby := Button.new()
	p_lobby.text = hud.tr("MATCH_LOBBY")
	p_lobby.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p_lobby.custom_minimum_size = Vector2(0, 36)
	p_lobby.pressed.connect(func() -> void:
		hud._set_paused(false)
		hud.return_to_lobby_requested.emit()
	)
	p_act_row.add_child(p_lobby)
