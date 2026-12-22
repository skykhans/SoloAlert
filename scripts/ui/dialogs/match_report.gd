extends RefCounted

static func open(hud: BattleHUD) -> void:
	var dialog := AcceptDialog.new()
	dialog.title = hud.tr("REPORT_TITLE")
	dialog.ok_button_text = hud.tr("REPORT_CLOSE")
	dialog.process_mode = Node.PROCESS_MODE_ALWAYS
	UITheme.attach_dialog(hud, dialog)
	dialog.visibility_changed.connect(func():
		if not dialog.visible: dialog.queue_free()
	)
	var report := hud.world_ref.report
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	dialog.add_child(box)
	for axis in [1, 2]:
		var chart := Control.new()
		chart.custom_minimum_size = Vector2(790, 132)
		chart.draw.connect(_draw_chart.bind(chart, report.samples, report.enemy_samples, axis))
		box.add_child(chart)
	var metrics := Label.new()
	var ratio := "%.2f" % (float(report.destroyed) / report.investment) if report.investment else "—"
	metrics.text = hud.tr("REPORT_COST") % [report.investment, report.destroyed, ratio]
	box.add_child(metrics)
	var stats: Dictionary = hud.world_ref.team_state[0].stats
	var exchange := Label.new()
	var kd := "%.2f" % (float(stats.units_killed) / stats.units_lost) if stats.units_lost else "—"
	exchange.text = hud.tr("REPORT_EXCHANGE") % [stats.units_killed, stats.units_lost, kd]
	box.add_child(exchange)
	var ranking := report.kills.keys()
	ranking.sort_custom(func(a, b): return report.kills[a] > report.kills[b])
	var entries := PackedStringArray()
	for name in ranking: entries.append("%s × %d" % [name, report.kills[name]])
	var lists := HBoxContainer.new()
	lists.add_theme_constant_override("separation", 18)
	box.add_child(lists)
	_list(lists, hud.tr("REPORT_TIMELINE"), report.timeline)
	_list(lists, hud.tr("REPORT_KILLS"), entries)
	dialog.popup_centered()

static func _list(row: Container, caption: String, entries: PackedStringArray) -> void:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(column)
	var heading := Label.new()
	heading.text = caption
	heading.add_theme_color_override("font_color", Color("ffd178"))
	column.add_child(heading)
	var body := RichTextLabel.new()
	body.custom_minimum_size.y = 140
	body.text = "\n".join(entries) if entries else "—"
	column.add_child(body)

static func _draw_chart(chart: Control, samples: PackedVector3Array, enemies: PackedVector3Array, axis: int) -> void:
	if samples.is_empty(): return
	var peak := 0.0
	for series in [samples, enemies]:
		for sample in series: peak = maxf(peak, sample[axis])
	var own := Color("72d4ff")
	var enemy := Color("ff987b")
	var label := chart.tr("REPORT_CREDITS" if axis == 1 else "REPORT_UNITS")
	chart.draw_rect(Rect2(Vector2.ZERO, chart.size), Color("101e28"))
	chart.draw_string(UITheme.FONT, Vector2(12, 21), label % int(peak), HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color("ffd178"))
	chart.draw_string(UITheme.FONT, Vector2(300, 21), chart.tr("REPORT_OWN") % int(samples[-1][axis]), HORIZONTAL_ALIGNMENT_LEFT, -1, 15, own)
	if not enemies.is_empty():
		chart.draw_string(UITheme.FONT, Vector2(515, 21), chart.tr("REPORT_ENEMY") % int(enemies[-1][axis]), HORIZONTAL_ALIGNMENT_LEFT, -1, 15, enemy)
	var start := samples[0].x
	var duration := samples[-1].x - start
	var width := chart.size.x - 24.0
	var ticks := clampi(int(duration), 0, 4)
	for i in ticks + 1:
		var fraction := float(i) / maxi(1, ticks)
		var sec := int(start + duration * fraction)
		var x := 12.0 + width * fraction
		chart.draw_line(Vector2(x, 30), Vector2(x, 104), Color("32424a"))
		chart.draw_string(UITheme.FONT, Vector2(x - 40.0 * fraction, 123), "%02d:%02d" % [sec / 60, sec % 60], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("a6bac4"))
	for i in 2:
		var series := samples if i == 0 else enemies
		if series.is_empty(): continue
		var points := PackedVector2Array()
		for sample in series:
			points.append(Vector2(12 + (sample.x - start) * width / maxf(duration, 0.001), 104 - sample[axis] * 74 / maxf(peak, 1)))
		if i == 1:
			for j in range(1, points.size()):
				chart.draw_dashed_line(points[j - 1], points[j], enemy, 2, 4)
		elif points.size() > 1:
			chart.draw_polyline(points, own, 2, true)
		chart.draw_circle(points[-1], 3, own if i == 0 else enemy)
