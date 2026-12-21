extends RefCounted

static func open(parent: Control, saving: bool, action: Callable) -> void:
	var dialog := AcceptDialog.new()
	dialog.title = parent.tr("SAVE_CHOOSE") if saving else parent.tr("MENU_LOAD")
	dialog.ok_button_text = parent.tr("SAVE_CANCEL")
	dialog.process_mode = Node.PROCESS_MODE_ALWAYS
	UITheme.attach_dialog(parent, dialog)
	dialog.visibility_changed.connect(func():
		if not dialog.visible:
			dialog.queue_free()
	)
	var rows := VBoxContainer.new()
	dialog.add_child(rows)
	for path in BattleWorld.SLOTS:
		if saving and path in BattleWorld.AUTO_HISTORY:
			continue
		var button := Button.new()
		button.custom_minimum_size = Vector2(520, 52)
		var exists := FileAccess.file_exists(path)
		var preview := parent.tr("SAVE_EMPTY")
		if exists:
			var d = JSON.parse_string(FileAccess.get_file_as_string(path))
			if d is Dictionary and d.has("team_state") and not BattleWorld.is_skirmish_save(d):
				preview = parent.tr("SAVE_INCOMPATIBLE")
				exists = false
			elif d is Dictionary and d.has_all(["elapsed", "map_id", "team_state"]):
				var title: String = d.map_id
				for item in GameData.MAPS:
					if item.id == d.map_id:
						title = item.name.split(" (")[0]
				var player: Dictionary = d.team_state["0"]
				if GameData.FACTIONS.has(player.get("faction")):
					title += " · " + GameData.FACTIONS[player.faction].short_name
					if player.has("country"): title += " / " + player.country
				if d.has("preview") and d.preview is String:
					var pixels := Marshalls.base64_to_raw(d.preview)
					var size := MatchPersistence.PREVIEW_SIZE
					if pixels.size() == size * size * 4:
						button.icon = ImageTexture.create_from_image(Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, pixels))
				var stamp := Time.get_datetime_string_from_unix_time(FileAccess.get_modified_time(path) + int(Time.get_time_zone_from_system().bias) * 60, true)
				preview = "%s  %02d:%02d  $%d  ·  %s" % [title, int(d.elapsed) / 60, int(d.elapsed) % 60, player.credits, stamp]
			else:
				preview = parent.tr("SAVE_UNREADABLE")
				exists = false
		button.text = "%s    %s" % [parent.tr(BattleWorld.SLOTS[path]), preview]
		button.disabled = not saving and not exists
		button.pressed.connect(func():
			dialog.hide()
			action.call(path)
		)
		rows.add_child(button)
	dialog.popup_centered()
