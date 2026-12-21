extends RefCounted
## Stateless builders for BattleHUD end-game and tactical pause dialogs.

static func build_all(hud: BattleHUD) -> void:
	build_end_overlay(hud)
	build_pause_overlay(hud)

static func build_end_overlay(hud: BattleHUD) -> void:
	hud._end_overlay = ColorRect.new()
	hud._end_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud._end_overlay.color = Color(0.02, 0.03, 0.05, 0.80)
	hud._end_overlay.visible = false
	hud._end_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	hud.add_child(hud._end_overlay)

	var end_center := CenterContainer.new()
	end_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud._end_overlay.add_child(end_center)

	var end_panel := PanelContainer.new()
	end_panel.custom_minimum_size = Vector2(510, 365)
	end_panel.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.FRAME))
	end_center.add_child(end_panel)

	var end_pad := MarginContainer.new()
	end_pad.add_theme_constant_override("margin_left", 26)
	end_pad.add_theme_constant_override("margin_right", 26)
	end_pad.add_theme_constant_override("margin_top", 22)
	end_pad.add_theme_constant_override("margin_bottom", 22)
	end_panel.add_child(end_pad)

	var end_vbox := VBoxContainer.new()
	end_vbox.add_theme_constant_override("separation", 16)
	end_pad.add_child(end_vbox)

	hud._end_title = Label.new()
	hud._end_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud._end_title.add_theme_font_size_override("font_size", 28)
	end_vbox.add_child(hud._end_title)

	var stats := GridContainer.new()
	stats.columns = 3
	stats.add_theme_constant_override("h_separation", 6)
	stats.add_theme_constant_override("v_separation", 6)
	stats.size_flags_vertical = Control.SIZE_EXPAND_FILL
	end_vbox.add_child(stats)
	for caption in [hud.tr("MATCH_DURATION"), hud.tr("MATCH_SCORE"), hud.tr("MATCH_INCOME"), hud.tr("MATCH_BUILDINGS"), hud.tr("MATCH_UNITS"), hud.tr("MATCH_ENEMY_INCOME"), hud.tr("MATCH_DESTROYED"), hud.tr("MATCH_KILLS"), hud.tr("MATCH_LOSSES")]:
		var cell := PanelContainer.new()
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.size_flags_vertical = Control.SIZE_EXPAND_FILL
		cell.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
		stats.add_child(cell)
		var pair := VBoxContainer.new()
		pair.alignment = BoxContainer.ALIGNMENT_CENTER
		cell.add_child(pair)
		var label := Label.new()
		label.text = caption
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.add_theme_color_override("font_color", Color("b5c4cb"))
		pair.add_child(label)
		var value := Label.new()
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		value.add_theme_font_size_override("font_size", 18)
		value.add_theme_color_override("font_color", Color("ffda86"))
		pair.add_child(value)
		hud._end_stats.append(value)

	hud._ranking.columns = 9
	hud._ranking.add_theme_constant_override("h_separation", 20)
	end_vbox.add_child(hud._ranking)
	var end_btns := HBoxContainer.new()
	end_btns.add_theme_constant_override("separation", 14)
	end_vbox.add_child(end_btns)

	var details := Button.new()
	details.text = hud.tr("REPORT_TITLE")
	details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	details.pressed.connect(func(): preload("res://scripts/ui/dialogs/match_report.gd").open(hud))
	end_btns.add_child(details)

	var replay_btn := Button.new()
	replay_btn.text = hud.tr("MATCH_REPLAY")
	replay_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	replay_btn.custom_minimum_size = Vector2(0, 44)
	UITheme.style_primary_cta(replay_btn)
	replay_btn.pressed.connect(func() -> void:
		hud._end_overlay.visible = false
		hud.restart_match_requested.emit()
	)
	end_btns.add_child(replay_btn)

	var lobby_btn := Button.new()
	lobby_btn.text = hud.tr("MATCH_LOBBY")
	lobby_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lobby_btn.custom_minimum_size = Vector2(0, 44)
	lobby_btn.pressed.connect(func() -> void:
		hud._end_overlay.visible = false
		hud.return_to_lobby_requested.emit()
	)
	end_btns.add_child(lobby_btn)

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

	var p_title := Label.new()
	p_title.text = hud.tr("MATCH_PAUSED")
	p_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p_title.add_theme_font_size_override("font_size", 22)
	p_title.add_theme_color_override("font_color", Color("ffe4ac"))
	pause_vbox.add_child(p_title)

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

	_add_audio_row(pause_vbox, "music", hud.tr("MATCH_MUSIC"))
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

static func show_match_finished(hud: BattleHUD, victory: bool, summary: Dictionary) -> void:
	var ps: Dictionary = summary.get("ally_stats", summary["player_stats"])
	var es: Dictionary = summary.get("opponent_stats", summary.get("enemy_stats", {}))
	var secs: int = int(summary["elapsed"])
	var mins: int = secs / 60
	var rem_s: int = secs % 60
	var score := BattleWorld.score(ps)
	var title := hud.tr("MATCH_VICTORY") if victory else hud.tr("MATCH_DEFEAT")
	if summary.get("timed", false):
		title = hud.tr("MATCH_POINTS_WIN") if victory else hud.tr("MATCH_POINTS_LOSS")
	if summary.get("draw", false): title = hud.tr("MATCH_POINTS_DRAW")
	hud._end_title.text = title
	hud._end_title.add_theme_color_override("font_color", Color("81ebd4") if victory else Color("ff805b"))
	var values := [
		"%02d:%02d" % [mins, rem_s], score, "$%d" % ps.get("credits_earned", 0),
		ps.get("buildings_built", 0), ps.get("units_built", 0), "$%d" % es.get("credits_earned", 0),
		ps.get("buildings_destroyed", 0), ps.get("units_killed", 0), ps.get("units_lost", 0),
	]
	for i in values.size():
		hud._end_stats[i].text = str(values[i])
	for cell in hud._ranking.get_children(): cell.free()
	_rank_row(hud, [hud.tr("MATCH_RANK"), hud.tr("SEAT_COMMANDER"), hud.tr("SEAT_TEAM"), hud.tr("MATCH_POINTS"), hud.tr("MATCH_TOTAL"), hud.tr("MATCH_MINING"), hud.tr("MATCH_KILLED"), hud.tr("MATCH_DEMOLISHED"), hud.tr("MATCH_LOST")], Color("ffe4ac"))
	var rank := 0
	var previous := -1
	for i in summary.standings.size():
		var row: Dictionary = summary.standings[i]
		if row.points != previous: rank = i + 1
		previous = row.points
		var st: Dictionary = row.stats
		var name := hud.tr("SEAT_PLAYER") if row.seat == 0 else hud.tr("SEAT_AI") % row.seat
		var team := str(row.side + 1)
		if row.eliminated: team += " · " + hud.tr("MATCH_ELIMINATED")
		_rank_row(hud, [rank, name + " · " + row.country, team, row.points, int(st.credits_earned), int(st.get("ore_delivered", 0)), int(st.units_killed), int(st.buildings_destroyed), int(st.units_lost)], GameData.COLORS[row.color])
	hud._end_overlay.visible = true
	hud.get_tree().paused = true

static func _rank_row(hud: BattleHUD, values: Array, color: Color) -> void:
	for i in values.size():
		var label := Label.new()
		label.text = str(values[i])
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if i == 1 else HORIZONTAL_ALIGNMENT_CENTER
		label.add_theme_color_override("font_color", color)
		hud._ranking.add_child(label)
