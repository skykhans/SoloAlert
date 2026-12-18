extends RefCounted
## Stateless helpers for BattleHUD power LED gauge, cameo build grid construction, radial overlay drawing, and slot refreshes.

static func draw_power_led(hud: BattleHUD) -> void:
	var led := hud._power_led
	var s: Vector2 = led.size
	if s.y < 20.0:
		return
	var segs: int = 20
	var pad_x: float = 5.0
	var pad_y: float = 4.0
	var seg_h: float = (s.y - pad_y * 2.0) / float(segs)
	var max_scale: float = maxf(140.0, float(maxi(hud._pow_prod, hud._pow_cons)) * 1.15)
	var lit_segs: int = int(round(clampf(float(hud._pow_prod) / max_scale, 0.0, 1.0) * float(segs)))
	var cons_y: float = s.y - pad_y - clampf(float(hud._pow_cons) / max_scale, 0.0, 1.0) * (s.y - pad_y * 2.0)

	var low_pow: bool = hud._pow_prod < hud._pow_cons
	for i in range(segs):
		var y_top: float = s.y - pad_y - float(i + 1) * seg_h + 1.0
		var r := Rect2(pad_x, y_top, s.x - pad_x * 2.0, maxf(2.0, seg_h - 2.0))
		var col := Color(0.12, 0.14, 0.17)
		if i < lit_segs:
			if low_pow:
				col = Color(0.95, 0.24, 0.20)
			elif hud._pow_prod < hud._pow_cons + 25:
				col = Color(0.98, 0.78, 0.18)
			else:
				var frac: float = float(i) / float(segs)
				col = Color("36bb9a").lerp(Color("c7f499"), frac)
		led.draw_rect(r, col)

	# Demand threshold marker line
	led.draw_line(Vector2(2.0, cons_y), Vector2(s.x - 2.0, cons_y), Color(1.0, 0.95, 0.95), 2.0)

static func rebuild_grid_slots(hud: BattleHUD, roster: Dictionary) -> void:
	hud._show_item_info(false)
	var page: Dictionary = hud._pages[hud.active_tab]
	page.roster = roster
	for ch in page.grid.get_children():
		ch.hide()
		ch.queue_free()
	hud._item_slots.clear()

	var catalog: Dictionary = GameData.BUILDINGS if hud.active_tab in ["main", "defense"] else GameData.UNITS
	var ids := roster.keys()
	ids.sort_custom(func(a, b): return catalog[a].cost < catalog[b].cost)
	for id in ids:
		var item_def := GameData.faction_item(catalog[id], roster[id], hud.world_ref.team_state[0].country)
		var slot := create_item_slot(hud, item_def, roster[id])
		page.grid.add_child(slot.btn)
		hud._item_slots.append(slot)

static func create_item_slot(hud: BattleHUD, item_def: Dictionary, fac: String) -> Dictionary:
	var item_id: String = str(item_def["id"])
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(96, 80)
	btn.clip_contents = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_stylebox_override("normal", UITheme.plate(UITheme.Plate.WELL))

	var tex_rect := TextureRect.new()
	tex_rect.set_anchors_preset(Control.PRESET_TOP_WIDE)
	tex_rect.offset_left = 3.0
	tex_rect.offset_right = -3.0
	tex_rect.offset_top = 3.0
	tex_rect.offset_bottom = 59.0
	tex_rect.texture = SpriteAtlas.get_icon(item_id, fac, hud.world_ref.team_state[0].country)
	tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex_rect.stretch_mode = TextureRect.STRETCH_SCALE
	tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(tex_rect)

	# Bottom dark nameplate strip
	var plate := ColorRect.new()
	plate.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	plate.offset_top = -20.0
	plate.color = Color("1d2626")
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(plate)

	var name_lbl := Label.new()
	name_lbl.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	name_lbl.offset_top = -20.0
	name_lbl.text = str(item_def["name"])
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_lbl.add_theme_font_size_override("font_size", 11)
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(name_lbl)

	# Top-left gold cost tag
	var cost_lbl := Label.new()
	cost_lbl.set_anchors_preset(Control.PRESET_TOP_LEFT)
	cost_lbl.offset_left = 5.0
	cost_lbl.offset_top = 3.0
	cost_lbl.text = "$" + str(item_def["cost"])
	cost_lbl.add_theme_font_size_override("font_size", 10)
	cost_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.28))
	cost_lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.9))
	cost_lbl.add_theme_constant_override("shadow_offset_x", 1)
	cost_lbl.add_theme_constant_override("shadow_offset_y", 1)
	cost_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(cost_lbl)

	# Custom Clockwise Radial Progress Overlay
	var slot_state := {
		"id": item_id,
		"def": item_def,
		"btn": btn,
		"progress": 0.0,
		"active": false,
		"ready": false,
		"paused": false,
	}
	var radial_ov := Control.new()
	radial_ov.set_anchors_preset(Control.PRESET_FULL_RECT)
	radial_ov.offset_bottom = -20
	radial_ov.clip_contents = true
	radial_ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
	radial_ov.draw.connect(func() -> void:
		draw_cameo_overlay(radial_ov, slot_state)
	)
	btn.add_child(radial_ov)
	btn.move_child(radial_ov, 1)
	slot_state["overlay"] = radial_ov

	var badge_lbl := Label.new()
	badge_lbl.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	badge_lbl.offset_left = -56.0
	badge_lbl.offset_top = 3.0
	badge_lbl.offset_right = -4.0
	badge_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	badge_lbl.add_theme_font_size_override("font_size", 11)
	badge_lbl.add_theme_color_override("font_color", Color(0.40, 1.0, 0.50))
	badge_lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.95))
	badge_lbl.add_theme_constant_override("shadow_offset_x", 1)
	badge_lbl.add_theme_constant_override("shadow_offset_y", 1)
	badge_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(badge_lbl)
	slot_state["badge"] = badge_lbl

	btn.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed:
			var mb := ev as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT:
				hud._on_slot_left_click(item_id, mb.shift_pressed)
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				hud._on_slot_right_click(item_id, mb.shift_pressed)
	)
	btn.mouse_exited.connect(hud._show_item_info.bind(false))
	btn.mouse_entered.connect(func() -> void:
		hud._show_item_info(true)
		var p_delta: int = int(item_def.get("power", 0))
		var p_str: String = ""
		if p_delta > 0:
			p_str = " | 电力+%d" % p_delta
		elif p_delta < 0:
			p_str = " | 耗电%d" % (-p_delta)
		hud._tooltip_label.text = "%s ($%d%s): %s" % [str(item_def["name"]), int(item_def["cost"]), p_str, str(item_def["desc"])]
		if item_id in hud.world_ref.team_state[0].stolen_plans:
			hud._tooltip_label.text += "\n实验室蓝图 · 任意己方兵营均可训练"
	)

	return slot_state

static func draw_cameo_overlay(ov: Control, st: Dictionary) -> void:
	var s: Vector2 = ov.size
	if s.x < 4.0 or s.y < 4.0:
		return
	if bool(st["ready"]):
		var pulse: float = 0.22 + 0.16 * sin(Time.get_ticks_msec() * 0.01)
		ov.draw_rect(Rect2(Vector2.ZERO, s), Color(0.25, 0.98, 0.45, pulse))
		ov.draw_rect(Rect2(1, 1, s.x - 2, s.y - 2), Color(0.35, 1.0, 0.55, 0.95), false, 2.0)
		return
	if not bool(st["active"]):
		return

	# Reveal the portrait clockwise while keeping the price and name readable.
	var prog: float = clampf(float(st["progress"]), 0.0, 1.0)
	var shade_col := Color(0.90, 0.68, 0.12, 0.38) if bool(st["paused"]) else Color(0.05, 0.10, 0.18, 0.56)
	if prog <= 0.0:
		ov.draw_rect(Rect2(Vector2.ZERO, s), shade_col)
	elif prog < 1.0:
		var center := s * 0.5
		var rad: float = s.length() * 0.62
		var start_ang: float = -PI * 0.5 + prog * TAU
		var end_ang: float = PI * 1.5
		if end_ang > start_ang:
			var pts := PackedVector2Array()
			pts.append(center)
			var steps: int = maxi(3, int(ceil((end_ang - start_ang) / 0.28)))
			for i in range(steps + 1):
				var a: float = lerpf(start_ang, end_ang, float(i) / float(steps))
				pts.append(center + Vector2.from_angle(a) * rad)
			ov.draw_polygon(pts, PackedColorArray([shade_col]))
	var accent := Color.GOLD if st.paused else Color.SKY_BLUE
	ov.draw_rect(Rect2(1, 1, s.x - 2, s.y - 2), accent, false, 1.5)
	ov.draw_rect(Rect2(1, s.y - 4, (s.x - 2) * prog, 3), accent)

static func refresh_slots(hud: BattleHUD) -> void:
	var w: BattleWorld = hud.world_ref
	var t: int = GameData.Team.PLAYER
	var roster := w.production_roster(t, hud.active_tab)
	if roster != hud._pages[hud.active_tab].roster:
		rebuild_grid_slots(hud, roster)

	var ready_b: String = w.get_ready_building(t)
	var stolen: Array = w.team_state[t].stolen_plans
	var sites: Array = w.team_state[t].training_sites
	for slot in hud._item_slots:
		var item_id: String = str(slot["id"])
		var btn: Button = slot["btn"]
		var badge: Label = slot["badge"]
		var ov: Control = slot["overlay"]
		var unlocked: bool = w.can_queue_item(t, item_id)
		var q_cnt: int = w.get_item_queue_count(t, item_id)
		var track: String = w.get_track_for_item(item_id)
		var active_entry: Dictionary = w.get_active_queue_entry(t, track)

		var prev_ready: bool = bool(slot["ready"])
		var prev_active: bool = bool(slot["active"])
		var prev_paused: bool = bool(slot["paused"])
		var prev_prog: float = float(slot["progress"])

		btn.disabled = not unlocked and q_cnt == 0
		if ready_b == item_id:
			slot["ready"] = true
			slot["active"] = false
			slot["progress"] = 1.0
			badge.text = "就绪!"
		elif not active_entry.is_empty() and str(active_entry["id"]) == item_id:
			var frac: float = clampf(float(active_entry["progress"]), 0.0, 1.0)
			slot["ready"] = false
			slot["active"] = true
			slot["progress"] = frac
			slot["paused"] = bool(active_entry["paused"])
			if slot.paused: badge.text = "暂停"
			elif frac >= 1.0: badge.text = "待出港"
			elif w.get_credits(t) == 0: badge.text = "缺资金"
			elif hud._pow_prod < hud._pow_cons: badge.text = "低电力"
			else: badge.text = "x" + str(q_cnt) if q_cnt > 1 else "%d%%" % int(frac * 100.0)
		else:
			slot["ready"] = false
			slot["active"] = false
			slot["progress"] = 0.0
			badge.text = ("x" + str(q_cnt)) if q_cnt > 0 else ""
			if q_cnt == 0 and item_id in stolen:
				badge.text = "蓝图"
			elif q_cnt == 0 and GameData.producer_for(slot.def) in sites and slot.def.has("weapon"):
				badge.text = "老兵"
			if item_id == "wing" and q_cnt == 0 and w.has_building_type(t, "airfield") and w._free_air_slots(t) <= 0:
				badge.text = "满机位"
		if bool(slot["ready"]) or bool(slot["ready"]) != prev_ready or bool(slot["active"]) != prev_active or bool(slot["paused"]) != prev_paused or absf(float(slot["progress"]) - prev_prog) > 0.002:
			ov.queue_redraw()
