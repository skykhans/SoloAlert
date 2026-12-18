extends RefCounted
## Stateless builders for BattleHUD alert banner, end-game victory/defeat modal, and tactical pause/settings modal.

static func build_all(hud: BattleHUD) -> void:
	build_alert_banner(hud)
	build_end_overlay(hud)
	build_pause_overlay(hud)

static func build_alert_banner(hud: BattleHUD) -> void:
	hud._alert_panel = PanelContainer.new()
	hud._alert_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	hud._alert_panel.offset_left = 14.0
	hud._alert_panel.offset_top = 12.0
	hud._alert_panel.offset_right = 560.0
	hud._alert_panel.offset_bottom = 48.0
	hud._alert_panel.visible = false
	hud._alert_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud._alert_panel.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.HEADER))
	hud.add_child(hud._alert_panel)

	hud._alert_label = Label.new()
	hud._alert_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud._alert_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hud._alert_label.add_theme_font_size_override("font_size", 14)
	hud._alert_label.add_theme_font_override("font", UITheme.get_bold_font())
	hud._alert_label.add_theme_constant_override("outline_size", 3)
	hud._alert_label.add_theme_color_override("font_outline_color", Color("0c1014"))
	hud._alert_panel.add_child(hud._alert_label)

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

	var stats_box := PanelContainer.new()
	stats_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stats_box.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
	end_vbox.add_child(stats_box)

	hud._end_stats = Label.new()
	hud._end_stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud._end_stats.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hud._end_stats.add_theme_font_size_override("font_size", 15)
	stats_box.add_child(hud._end_stats)

	var end_btns := HBoxContainer.new()
	end_btns.add_theme_constant_override("separation", 14)
	end_vbox.add_child(end_btns)

	var replay_btn := Button.new()
	replay_btn.text = "▶ 再来一局"
	replay_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	replay_btn.custom_minimum_size = Vector2(0, 44)
	UITheme.style_primary_cta(replay_btn)
	replay_btn.pressed.connect(func() -> void:
		hud._end_overlay.visible = false
		hud.restart_match_requested.emit()
	)
	end_btns.add_child(replay_btn)

	var lobby_btn := Button.new()
	lobby_btn.text = "返回主界面"
	lobby_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lobby_btn.custom_minimum_size = Vector2(0, 44)
	lobby_btn.pressed.connect(func() -> void:
		hud._end_overlay.visible = false
		hud.return_to_lobby_requested.emit()
	)
	end_btns.add_child(lobby_btn)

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
	p_panel.custom_minimum_size = Vector2(440, 445)
	p_panel.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.FRAME))
	p_center.add_child(p_panel)

	var p_pad := MarginContainer.new()
	p_pad.add_theme_constant_override("margin_left", 24)
	p_pad.add_theme_constant_override("margin_right", 24)
	p_pad.add_theme_constant_override("margin_top", 20)
	p_pad.add_theme_constant_override("margin_bottom", 20)
	p_panel.add_child(p_pad)

	var pause_vbox := VBoxContainer.new()
	pause_vbox.add_theme_constant_override("separation", 12)
	p_pad.add_child(pause_vbox)

	var p_title := Label.new()
	p_title.text = "战局暂停 · TACTICAL PAUSE"
	p_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p_title.add_theme_font_size_override("font_size", 22)
	p_title.add_theme_color_override("font_color", Color(0.98, 0.84, 0.28))
	pause_vbox.add_child(p_title)

	var spd_lbl := Label.new()
	spd_lbl.text = "游戏倍速:"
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

	var vol_lbl := Label.new()
	vol_lbl.text = "音效音量:"
	pause_vbox.add_child(vol_lbl)

	hud._vol_slider = HSlider.new()
	hud._vol_slider.min_value = 0.0
	hud._vol_slider.max_value = 1.0
	hud._vol_slider.step = 0.05
	hud._vol_slider.value = Profile.option("volume", 0.75)
	hud._vol_slider.value_changed.connect(func(v: float) -> void:
		AudioSynth.set_volume_linear(v)
		Profile.put("volume", v)
		Profile.put("mute", AudioSynth.muted)
		hud._mute_btn.text = "静" if AudioSynth.muted else "声"
	)
	pause_vbox.add_child(hud._vol_slider)

	hud._pause_edge_btn = Button.new()
	hud._pause_edge_btn.text = "鼠标贴边滚屏: 开启"
	hud._pause_edge_btn.toggle_mode = true
	hud._pause_edge_btn.button_pressed = Profile.option("edge", true)
	if not hud._pause_edge_btn.button_pressed:
		hud._pause_edge_btn.text = "鼠标贴边滚屏: 关闭"
	hud._pause_edge_btn.pressed.connect(func() -> void:
		if hud.world_ref != null and hud.world_ref.camera != null:
			hud.world_ref.camera.edge_scroll_enabled = hud._pause_edge_btn.button_pressed
			Profile.put("edge", hud._pause_edge_btn.button_pressed)
		hud._pause_edge_btn.text = "鼠标贴边滚屏: 开启" if hud._pause_edge_btn.button_pressed else "鼠标贴边滚屏: 关闭"
		AudioSynth.play("click")
	)
	pause_vbox.add_child(hud._pause_edge_btn)

	var p_bgm_btn := Button.new()
	p_bgm_btn.text = "背景音乐: 开启" if AudioSynth.bgm_enabled else "背景音乐: 关闭"
	p_bgm_btn.toggle_mode = true
	p_bgm_btn.button_pressed = AudioSynth.bgm_enabled
	p_bgm_btn.pressed.connect(func() -> void:
		AudioSynth.set_bgm_enabled(p_bgm_btn.button_pressed)
		Profile.put("music", p_bgm_btn.button_pressed)
		p_bgm_btn.text = "背景音乐: 开启" if p_bgm_btn.button_pressed else "背景音乐: 关闭"
		AudioSynth.play("click")
	)
	pause_vbox.add_child(p_bgm_btn)

	var sl_row := HBoxContainer.new()
	sl_row.add_theme_constant_override("separation", 10)
	pause_vbox.add_child(sl_row)

	for saving in [true, false]:
		var button := Button.new()
		button.text = "保存战局" if saving else "读取战局"
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, 34)
		button.pressed.connect(func():
			preload("res://scripts/ui/dialogs/save_slots.gd").open(hud, saving, func(path):
				var ok := hud.world_ref.save_match(path) if saving else hud.world_ref.load_match(path)
				if ok:
					if not saving:
						hud.bind_world(hud.world_ref)
					hud._set_paused(false)
					AudioSynth.play("ready")
				else:
					hud._on_status_message("存档操作失败" if saving else hud.world_ref.load_error, Color.ORANGE_RED)
			)
		)
		sl_row.add_child(button)

	var resume_btn := Button.new()
	resume_btn.text = "▶ 继续战斗 (Esc)"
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
	p_restart.text = "重新开局"
	p_restart.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p_restart.custom_minimum_size = Vector2(0, 36)
	p_restart.pressed.connect(func() -> void:
		hud._set_paused(false)
		hud.restart_match_requested.emit()
	)
	p_act_row.add_child(p_restart)

	var p_lobby := Button.new()
	p_lobby.text = "返回主界面"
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
	var score: int = int(ps.get("units_killed", 0)) * 40 + int(ps.get("buildings_destroyed", 0)) * 250 + int(ps.get("credits_earned", 0)) / 25
	hud._end_title.text = "对战胜利 · VICTORY!" if victory else "对战失败 · DEFEAT"
	hud._end_title.add_theme_color_override("font_color", Color(0.35, 0.96, 0.45) if victory else Color(0.96, 0.25, 0.25))
	hud._end_stats.text = (
		"交战时长: %02d:%02d   |   指挥评分: %d\n\n" % [mins, rem_s, score] +
		"建造建筑: %d   |   摧毁敌军建筑: %d\n" % [int(ps.get("buildings_built", 0)), int(ps.get("buildings_destroyed", 0))] +
		"训练单位: %d   |   歼敌数量: %d   |   战损: %d\n" % [int(ps.get("units_built", 0)), int(ps.get("units_killed", 0)), int(ps.get("units_lost", 0))] +
		"累计收入 $%d   |   敌方收入 $%d" % [int(ps.get("credits_earned", 0)), int(es.get("credits_earned", 0))]
	)
	hud._end_overlay.visible = true
	hud.get_tree().paused = true
