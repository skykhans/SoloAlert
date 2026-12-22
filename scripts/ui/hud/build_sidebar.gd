extends RefCounted
## Stateless helpers for BattleHUD power meter, cameo build grid construction and slot refreshes.

const BUILD_ORDER := {
	"power_plant": 0, "refinery": 1, "barracks": 2, "war_factory": 3,
	"airfield": 4, "radar": 4, "joint_command": 4, "dock": 5, "tech_center": 6, "air_base": 7,
}
const PRICE_COLOR := Color("ffcf60")
const BADGE_COLOR := Color("89ffd2")
const LOCKED_TEXT := Color("a0a8ae")
const PROGRESS_COLOR := {"allied": Color.SKY_BLUE, "china": Color("69ffe0"), "soviet": Color("ff9854")}
static var _locked_material := ShaderMaterial.new()

static func _static_init() -> void:
	_locked_material.shader = preload("res://art/shaders/locked_cameo.gdshader")

static func building_hint(w: BattleWorld, item_id: String) -> String:
	if item_id == "dock" and not w.battle_map.has_water():
		return w.tr("BUILD_NO_WATER")
	var item: Dictionary = GameData.BUILDINGS[item_id]
	var yard := w.find_primary_building(0, "con_yard", GameData.producer_faction(item, w.team_state[0].country))
	if yard == null: return w.tr("GAME_DEPLOY_HINT")
	var missing := PackedStringArray()
	for tag in item.requires:
		if w.has_tech_requirements(0, [tag]): continue
		var id: String = GameData.FACTIONS[yard.faction].radar if tag == "radar" else tag
		missing.append(GameData.faction_item(GameData.BUILDINGS[id], yard.faction, w.team_state[0].country).name)
	return w.tr("BUILD_REQUIRES") % "、".join(missing)

static func plate(faction: String, x: int, y: int, width: int, height: int) -> StyleBoxTexture:
	var box := StyleBoxTexture.new()
	box.texture = SpriteAtlas.command_texture(faction)
	box.region_rect = Rect2(x, y, width, height)
	box.set_content_margin_all(0)
	return box

static func apply_livery(hud: BattleHUD, faction: String) -> void:
	var x := 304 if faction == "soviet" else 0
	var body := plate(faction, x, 304, 304, 56)
	body.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	hud._sidebar.add_theme_stylebox_override("panel", body)
	var header := plate(faction, x, 240, 304, 64)
	header.content_margin_left = 9
	header.content_margin_right = 21
	header.content_margin_top = 10
	header.content_margin_bottom = 10
	hud._header.add_theme_stylebox_override("panel", header)
	var radar := plate(faction, x, 0, 304, 240)
	radar.content_margin_left = 40
	radar.content_margin_right = 40
	radar.content_margin_top = 14
	radar.content_margin_bottom = 14
	hud._radar_frame.add_theme_stylebox_override("panel", radar)
	var face := plate(faction, x + 128,396,68,36)
	var paint := plate(faction, x + 128,360,68,36)
	for button: Button in hud._tab_buttons.values():
		button.add_theme_stylebox_override("normal", face)
		button.add_theme_stylebox_override("pressed", paint)
		button.add_theme_stylebox_override("hover_pressed", paint)
	var tools := plate(faction, x + 196,360,108,36)
	var active := plate(faction, x + 196,396,108,36)
	for button in [hud._repair_btn, hud._sell_btn]:
		button.add_theme_stylebox_override("normal", tools)
		button.add_theme_stylebox_override("pressed", active)
		button.add_theme_stylebox_override("hover_pressed", active)
	hud._country_label.add_theme_color_override("font_color", GameData.FACTIONS[faction].accent)

static func header_button(row: HBoxContainer, draw_icon: Callable) -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(32, 30)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var frame := UITheme.instrument(Rect2(151, 73, 62, 26), 4)
	for state in ["normal", "hover", "pressed"]:
		button.add_theme_stylebox_override(state, frame)
	button.draw.connect(func() -> void:
		var color := Color("ffda86") if button.is_hovered() else Color("c4d9e6")
		draw_icon.call(button, button.size * 0.5, color)
	)
	row.add_child(button)
	return button

static func draw_pause(button: Button, center: Vector2, color: Color) -> void:
	for x in [-6, 2]:
		button.draw_rect(Rect2(center + Vector2(x, -7), Vector2(4, 14)), color)

static func draw_speaker(button: Button, center: Vector2, color: Color) -> void:
	button.draw_set_transform(center)
	button.draw_colored_polygon(PackedVector2Array([
		Vector2(-9, -3), Vector2(-5, -3), Vector2(0, -7),
		Vector2(0, 7), Vector2(-5, 3), Vector2(-9, 3)
	]), color)
	if AudioSynth.muted:
		for side in [-1, 1]:
			button.draw_line(Vector2(3, side * 3), Vector2(9, -side * 3), Color("ff8365"), 2, true)
	else:
		for radius in [5, 9]:
			button.draw_arc(Vector2.ZERO, radius, -0.8, 0.8, 12, color, 1.7, true)
	button.draw_set_transform(Vector2.ZERO)

# The brass pointer and the 25 illuminated cells share a scale, even during an overload.
static func draw_power_meter(hud: BattleHUD) -> void:
	var meter := hud._power_meter
	var output := hud._pow_prod
	var demand := hud._pow_cons
	var scale := maxf(140.0, maxi(output, demand) * 1.15)
	var state := 2 if output < demand else 1 if output < demand + 20 else 0
	var color: Color = [Color("81ebd4"), Color("ffd276"), Color("ff805b")][state]
	var width := roundi(25 * output / scale) * 6
	var needle := 32 + roundi(150 * demand / scale)
	var sheet := UITheme.INSTRUMENTS
	var panel := Rect2(0, 0, 276, 28)
	meter.draw_texture_rect_region(sheet, panel, panel)
	if width > 0:
		meter.draw_texture_rect_region(sheet, Rect2(32, 10, width, 11), Rect2(0, 28 + 11 * state, width, 11))
	meter.draw_texture_rect_region(sheet, Rect2(needle - 5, 4, 11, 20), Rect2(150, 28, 11, 20))
	var text := "%d/%d" % [demand, output]
	meter.draw_string(UITheme.FONT, Vector2(191, 19), text, HORIZONTAL_ALIGNMENT_CENTER, 80, 14 if text.length() < 9 else 12, color)

static func rebuild_grid_slots(hud: BattleHUD, roster: Dictionary) -> void:
	hud._tooltip_label.hide()
	var page: Dictionary = hud._pages[hud.active_tab]
	page.roster = roster
	for ch in page.grid.get_children():
		ch.hide()
		ch.queue_free()
	hud._item_slots.clear()

	var catalog: Dictionary = GameData.BUILDINGS if hud.active_tab in ["main", "defense"] else GameData.UNITS
	var ids := roster.keys()
	ids.sort_custom(func(a, b):
		if hud.active_tab == "main":
			var left: int = BUILD_ORDER.get(a, BUILD_ORDER.size())
			var right: int = BUILD_ORDER.get(b, BUILD_ORDER.size())
			if left != right: return left < right
		return catalog[a].cost < catalog[b].cost
	)
	for id in ids:
		var item_def := GameData.faction_item(catalog[id], roster[id], hud.world_ref.team_state[0].country)
		var slot := create_item_slot(hud, item_def, roster[id])
		page.grid.add_child(slot.btn)
		hud._item_slots.append(slot)

static func create_item_slot(hud: BattleHUD, item_def: Dictionary, fac: String) -> Dictionary:
	var item_id: String = str(item_def["id"])
	var portrait := SpriteAtlas.portrait_key(item_id, fac)
	var btn := Button.new()
	UITheme.setup_button(btn)
	btn.custom_minimum_size = Vector2(112, 89)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.clip_contents = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_stylebox_override("normal", UITheme.plate(UITheme.Plate.BUTTON))

	var tex_rect := TextureRect.new()
	tex_rect.set_anchors_preset(Control.PRESET_TOP_WIDE)
	tex_rect.offset_left = 3.0
	tex_rect.offset_right = -3.0
	tex_rect.offset_top = 3.0
	tex_rect.offset_bottom = 69.0
	tex_rect.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	tex_rect.texture = SpriteAtlas.get_icon(item_id, fac, hud.world_ref.team_state[0].country)
	tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(tex_rect)

	var name_lbl := Label.new()
	name_lbl.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	name_lbl.offset_top = -20.0
	name_lbl.text = str(item_def["name"])
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_lbl.add_theme_font_size_override("font_size", 13 if name_lbl.text.length() >= 9 else 15)
	name_lbl.add_theme_constant_override("outline_size", 2)
	name_lbl.add_theme_color_override("font_outline_color", Color("101719"))
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(name_lbl)

	# Top-left gold cost tag
	var cost_lbl := Label.new()
	cost_lbl.set_anchors_preset(Control.PRESET_TOP_LEFT)
	cost_lbl.offset_left = 7.0
	cost_lbl.offset_top = 4.0
	cost_lbl.text = "$" + str(item_def["cost"])
	cost_lbl.add_theme_font_size_override("font_size", 14)
	cost_lbl.add_theme_color_override("font_color", PRICE_COLOR)
	cost_lbl.add_theme_constant_override("outline_size", 3)
	cost_lbl.add_theme_color_override("font_outline_color", Color("0e100f"))
	cost_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(cost_lbl)

	var slot_state := {
		"id": item_id,
		"def": item_def,
		"btn": btn,
		"icon": tex_rect,
		"name_label": name_lbl,
		"cost_label": cost_lbl,
		"progress": 0.0,
		"active": false,
		"ready": false,
		"paused": false,
	}
	var badge_lbl := Label.new()
	badge_lbl.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	badge_lbl.offset_left = -56.0
	badge_lbl.offset_top = 3.0
	badge_lbl.offset_right = -4.0
	badge_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	badge_lbl.add_theme_font_size_override("font_size", 13)
	badge_lbl.add_theme_color_override("font_color", BADGE_COLOR)
	badge_lbl.add_theme_constant_override("outline_size", 3)
	badge_lbl.add_theme_color_override("font_outline_color", Color("081213"))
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
			elif mb.button_index == MOUSE_BUTTON_MIDDLE and SpriteAtlas.has_portrait(portrait):
				hud.show_portrait(item_def, portrait, fac)
	)
	btn.mouse_exited.connect(hud._tooltip_label.hide)
	btn.mouse_entered.connect(func() -> void:
		hud._tooltip_label.show()
		var p_delta: int = int(item_def.get("power", 0))
		var p_str: String = ""
		if p_delta > 0:
			p_str = hud.tr("BUILD_POWER") % p_delta
		elif p_delta < 0:
			p_str = hud.tr("BUILD_DEMAND") % (-p_delta)
		hud._tooltip_label.text = "%s   $%d%s\n%s" % [str(item_def["name"]), int(item_def["cost"]), p_str, str(item_def["desc"])]
		if item_def.has("weapon"):
			var reach := float(item_def.weapon.range) / GameData.TILE_SIZE
			var minimum := float(item_def.weapon.get("min_range", 0.0)) / GameData.TILE_SIZE
			var span := "%.2f–%.2f" % [minimum, reach] if minimum > 0 else "%.2f" % reach
			hud._tooltip_label.text += "\n" + hud.tr("BUILD_RANGE") % span
		if item_def.get("producer") == "dock":
			hud._tooltip_label.text += "\n" + hud.tr("BUILD_SAIL_SPEED") % (float(item_def.speed) / GameData.TILE_SIZE)
		if btn.disabled and item_id in GameData.BUILDINGS:
			hud._tooltip_label.text += "\n" + building_hint(hud.world_ref, item_id)
		if item_def.tab == "vehicle":
			hud._tooltip_label.text += "\n" + hud.tr("BUILD_LINE_" + GameData.production_track(item_id).to_upper())
		if item_id in hud.world_ref.team_state[0].stolen_plans:
			hud._tooltip_label.text += hud.tr("BUILD_BLUEPRINT_HINT")
		if SpriteAtlas.has_portrait(portrait):
			hud._tooltip_label.text += "\n" + hud.tr("BUILD_INSPECT")
	)

	return slot_state

static func vehicle_group_hint(w: BattleWorld, track: String) -> String:
	if track == "naval":
		if not w.battle_map.has_water(): return w.tr("BUILD_NO_WATER")
		return w.tr("BUILD_REQUIRES") % GameData.BUILDINGS.dock.name
	if track == "vehicle": return w.tr("BUILD_REQUIRES") % GameData.BUILDINGS.war_factory.name
	if w.get_team_faction(0) == "china":
		var needs := PackedStringArray()
		for id in GameData.UNITS.wing_loong.requires:
			if not w.has_building_type(0, id): needs.append(GameData.BUILDINGS[id].name)
		return w.tr("BUILD_REQUIRES") % "、".join(needs)
	if w.get_team_faction(0) == "allied": return w.tr("BUILD_REQUIRES") % GameData.BUILDINGS.airfield.name
	var missing := PackedStringArray()
	for id in GameData.UNITS.kirov.requires:
		if w.find_primary_building(0, id, "soviet" if id == "war_factory" else "both") == null:
			missing.append(GameData.BUILDINGS[id].name)
	return w.tr("BUILD_REQUIRES") % "、".join(missing)

static func _has_vehicle_production(w: BattleWorld) -> bool:
	for id in GameData.UNITS:
		var item: Dictionary = GameData.UNITS[id]
		if item.tab != "vehicle" or not w.has_building_type(0, GameData.producer_for(item)): continue
		if w._has_production_access(0, item, w.production_faction(0, item)): return true
	return false

static func refresh_tabs(hud: BattleHUD) -> void:
	var w := hud.world_ref
	var tabs := hud._tab_buttons
	var yard := w.has_building_type(0, "con_yard")
	UITheme.set_button_disabled(tabs.main, not yard)
	UITheme.set_button_disabled(tabs.defense, not yard)
	UITheme.set_button_disabled(tabs.infantry, not w.has_building_type(0, "barracks"))
	UITheme.set_button_disabled(tabs.vehicle, not _has_vehicle_production(w))
	if tabs[hud.active_tab].disabled:
		hud._tooltip_label.hide()
		for tab in tabs:
			if not tabs[tab].disabled:
				hud.active_tab = tab
				break
	for tab in tabs:
		var selected: bool = tab == hud.active_tab and not tabs[tab].disabled
		tabs[tab].button_pressed = selected
		hud._pages[tab].scroll.visible = selected
	hud._vehicle_groups.visible = tabs.vehicle.button_pressed

static func vehicle_roster(hud: BattleHUD, roster: Dictionary) -> Dictionary:
	var w := hud.world_ref
	var groups := {}
	for track in hud._vehicle_buttons: groups[track] = {}
	for id in roster:
		groups[GameData.production_track(id)][id] = roster[id]
	var available := []
	for track in hud._vehicle_buttons:
		var button: Button = hud._vehicle_buttons[track]
		var count := w.get_queue_size(0, track)
		button.text = hud.tr(hud.VEHICLE_GROUPS[track]) + (" · %d" % count if count else "")
		var locked: bool = count == 0 and not groups[track].keys().any(func(id):
			return w._has_production_access(0, GameData.UNITS[id], roster[id])
		)
		UITheme.set_button_disabled(button, locked)
		button.tooltip_text = vehicle_group_hint(w, track) if button.disabled else ""
		if not button.disabled: available.append(track)
	if hud._vehicle_track not in available:
		hud._vehicle_track = available.front()
		hud._pages.vehicle.scroll.scroll_vertical = 0
	for track in hud._vehicle_buttons:
		hud._vehicle_buttons[track].button_pressed = track == hud._vehicle_track
	return groups[hud._vehicle_track]

static func refresh_slots(hud: BattleHUD) -> void:
	var w: BattleWorld = hud.world_ref
	var t: int = GameData.Team.PLAYER
	var roster := w.production_roster(t, hud.active_tab)
	if hud.active_tab == "vehicle":
		roster = vehicle_roster(hud, roster)
	if roster != hud._pages[hud.active_tab].roster:
		rebuild_grid_slots(hud, roster)

	if hud._item_slots.is_empty(): return
	var track := w.get_track_for_item(hud._item_slots[0].id)
	var ready_b := w.get_ready_building(t, track)
	var active_entry := w.get_active_queue_entry(t, track)
	var counts := {}
	if not ready_b.is_empty(): counts[ready_b] = 1
	for entry in w.get_queue(t, track):
		counts[entry.id] = counts.get(entry.id, 0) + 1
	var stolen: Array = w.team_state[t].stolen_plans
	var sites: Array = w.team_state[t].training_sites
	for slot in hud._item_slots:
		var item_id: String = str(slot["id"])
		var btn: Button = slot["btn"]
		var badge: Label = slot["badge"]
		var unlocked: bool = w.can_queue_item(t, item_id)
		var q_cnt: int = counts.get(item_id, 0)

		var prev_ready: bool = bool(slot["ready"])
		var prev_active: bool = bool(slot["active"])
		var prev_paused: bool = bool(slot["paused"])
		var prev_prog: float = float(slot["progress"])

		var locked := not unlocked and q_cnt == 0
		var lock_changed := btn.disabled != locked
		if lock_changed:
			UITheme.set_button_disabled(btn, locked)
			slot.name_label.modulate = LOCKED_TEXT if locked else Color.WHITE
			slot.cost_label.add_theme_color_override("font_color", LOCKED_TEXT if locked else PRICE_COLOR)
			badge.add_theme_color_override("font_color", Color("d3d8dc") if locked else BADGE_COLOR)
		slot["paused"] = false
		if ready_b == item_id:
			slot["ready"] = true
			slot["active"] = false
			slot["progress"] = 1.0
			badge.text = hud.tr("BUILD_READY_MORE") % (q_cnt - 1) if q_cnt > 1 else hud.tr("BUILD_READY")
		elif not active_entry.is_empty() and str(active_entry["id"]) == item_id:
			var frac: float = clampf(float(active_entry["progress"]), 0.0, 1.0)
			slot["ready"] = false
			slot["active"] = true
			slot["progress"] = frac
			slot["paused"] = bool(active_entry["paused"])
			if slot.paused: badge.text = hud.tr("HUD_PAUSE")
			elif w.air_slots_full(t, item_id): badge.text = hud.tr("BUILD_SLOT_FULL") + " ×%d" % q_cnt
			elif frac >= 1.0: badge.text = hud.tr("BUILD_DEPARTURE")
			elif w.get_credits(t) == 0: badge.text = hud.tr("BUILD_FUNDS")
			elif hud._pow_prod < hud._pow_cons: badge.text = hud.tr("BUILD_POWER_LOW")
			else: badge.text = "x" + str(q_cnt) if q_cnt > 1 else ""
		else:
			slot["ready"] = false
			slot["active"] = false
			slot["progress"] = 0.0
			badge.text = ("x" + str(q_cnt)) if q_cnt > 0 else ""
			if btn.disabled and track in GameData.STRUCTURE_TRACKS:
				badge.text = hud.tr("BUILD_LOCKED")
			elif q_cnt == 0 and item_id in stolen:
				badge.text = hud.tr("BUILD_BLUEPRINT")
			elif q_cnt == 0 and GameData.producer_for(slot.def) in sites and slot.def.has("weapon"):
				badge.text = hud.tr("BUILD_VETERAN")
			if not locked and q_cnt == 0 and w.air_slots_full(t, item_id):
				badge.text = hud.tr("BUILD_SLOT_FULL")
		if not lock_changed and slot.ready == prev_ready and slot.active == prev_active and slot.paused == prev_paused and slot.progress == prev_prog:
			continue
		if not slot.active and not slot.ready:
			slot.icon.material = _locked_material if locked else null
			continue
		var effect: ShaderMaterial = slot.icon.material
		if not prev_active and not prev_ready:
			effect = ShaderMaterial.new()
			effect.shader = preload("res://art/shaders/production_cameo.gdshader")
			slot.icon.material = effect
		effect.set_shader_parameter("progress", slot.progress)
		effect.set_shader_parameter("ready", slot.ready)
		effect.set_shader_parameter("accent", Color.GOLD if slot.paused else PROGRESS_COLOR[w.get_team_faction(t)])
