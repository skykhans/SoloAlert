extends VBoxContainer
## Inline roster. Hidden seats retain their choices when the opponent count changes.

signal changed

@onready var _spawn_labels := [tr("SEAT_SW"), tr("SEAT_NE"), tr("SEAT_NW"), tr("SEAT_SE"), tr("SEAT_WEST"), tr("SEAT_EAST"), tr("SEAT_NORTH"), tr("SEAT_SOUTH")]
const WIDTHS := [66, 178, 62, 124, 80, 104, 74]
const DIFFICULTIES := SkirmishAI.DIFFICULTIES
const DEFAULT_STYLES := [SkirmishAI.Style.BALANCED, SkirmishAI.Style.DEFEND, SkirmishAI.Style.RAID,
	SkirmishAI.Style.AIR, SkirmishAI.Style.RUSH, SkirmishAI.Style.ECONOMY, SkirmishAI.Style.TECH]
const RANDOM_SPAWN := 8
var rows: Array[Dictionary] = []
var seats: Array[Dictionary] = []
var _spawns := range(8)
var _colors := range(8)
var _teams := range(8)
var _count := 2

func _ready() -> void:
	var header := HBoxContainer.new()
	add_child(header)
	for text in [tr("SEAT_COMMANDER"), tr("SEAT_FACTION"), tr("SEAT_TEAM"), tr("SEAT_SPAWN"), tr("SEAT_STYLE"), tr("SEAT_DIFFICULTY"), tr("SEAT_COLOR")]:
		var title := Label.new()
		title.text = text
		title.custom_minimum_size.x = WIDTHS[header.get_child_count()]
		title.add_theme_color_override("font_color", Color("e6c38a"))
		header.add_child(title)
	var countries: Array = GameData.ALL_COUNTRIES
	var names := countries.map(func(c): return GameData.FACTIONS[GameData.country_faction(c)].short_name + " · " + c)
	for i in 8:
		var row := HBoxContainer.new()
		add_child(row)
		var player := Label.new()
		player.custom_minimum_size.x = WIDTHS[0]
		player.text = tr("SEAT_PLAYER") if i == 0 else tr("SEAT_AI") % i
		player.add_theme_font_size_override("font_size", 16)
		player.add_theme_color_override("font_color", GameData.COLORS[i])
		row.add_child(player)
		var nation := HBoxContainer.new()
		nation.custom_minimum_size.x = WIDTHS[1]
		row.add_child(nation)
		var crest := TextureRect.new()
		crest.custom_minimum_size.x = 34
		crest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		crest.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		crest.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		nation.add_child(crest)
		var faction: String = "allied" if i % 2 == 0 else "soviet"
		var initial: String = GameData.COUNTRIES[faction][i / 2]
		var country := _options(nation, names + [tr("SEAT_RANDOM_COUNTRY")], countries.find(initial), 0)
		country.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for j in countries.size():
			country.set_item_metadata(j, countries[j])
			country.get_popup().set_item_tooltip(j, GameData.country_description(countries[j]))
		var team := _options(row, ["2", "3", "4", "5", "6", "7", "8"] if i else ["1"], maxi(0, i - 1), WIDTHS[2])
		team.disabled = i == 0
		team.tooltip_text = tr("SEAT_TEAM_HINT")
		var spawn := _options(row, _spawn_labels + [tr("SEAT_RANDOM")], i, WIDTHS[3])
		spawn.tooltip_text = tr("SEAT_SWAP_SPAWN")
		var style := _options(row, [tr("SEAT_BALANCED"), tr("SEAT_RUSH"), tr("SEAT_DEFEND"), tr("SEAT_ECO"), tr("SEAT_ARMOR"), tr("SEAT_AIR"), tr("SEAT_NAVY"), tr("SEAT_RAID"), tr("SEAT_TECH")] if i else [tr("SEAT_MANUAL")], DEFAULT_STYLES[i - 1] if i else 0, WIDTHS[4])
		style.disabled = i == 0
		var difficulty := _options(row, [tr("MENU_EASY"), tr("MENU_NORMAL"), tr("MENU_BRUTAL"), tr("MENU_FAIR_HARD")] if i else ["—"], 1 if i else 0, WIDTHS[5])
		difficulty.disabled = i == 0
		if i: difficulty.get_popup().set_item_tooltip(3, tr("MENU_FAIR_HARD_HINT"))
		var color := _options(row, [tr("SEAT_BLUE"), tr("SEAT_RED"), tr("SEAT_GREEN"), tr("SEAT_YELLOW"), tr("SEAT_PURPLE"), tr("SEAT_CYAN"), tr("SEAT_ORANGE"), tr("SEAT_PINK")], i, WIDTHS[6])
		color.tooltip_text = tr("SEAT_SWAP_COLOR")
		rows.append({"row":row, "player":player, "difficulty":difficulty, "color":color, "crest":crest, "country":country, "team":team, "spawn":spawn, "style":style})
		if i:
			team.item_selected.connect(func(index):
				_teams[i] = index + 1
				_update_seats()
			)
		for option in [country, style, difficulty]:
			option.item_selected.connect(func(_index): _update_seats())
		spawn.item_selected.connect(_exchange.bind(i, "spawn", _spawns))
		color.item_selected.connect(_exchange.bind(i, "color", _colors))
	set_opponents(1)

func _options(parent: Container, items: Array, selected: int, width: int) -> OptionButton:
	var box := OptionButton.new()
	box.custom_minimum_size.x = width
	box.add_theme_font_size_override("font_size", 15)
	for item in items: box.add_item(item)
	box.select(selected)
	parent.add_child(box)
	return box

func set_map(map_id: String) -> void:
	var labels := _spawn_labels
	match map_id:
		"polar_sound": labels = [tr("SEAT_SW"), tr("SEAT_NE"), tr("SEAT_NW"), tr("SEAT_SE"), tr("SEAT_WEST_SOUTH"), tr("SEAT_EAST_NORTH"), tr("SEAT_WEST_NORTH"), tr("SEAT_EAST_SOUTH")]
		"split_coast", "tidal_bay": labels = [tr("SEAT_SW"), tr("SEAT_NE"), tr("SEAT_NW"), tr("SEAT_SE"), tr("SEAT_SOUTH_WEST"), tr("SEAT_NORTH_EAST"), tr("SEAT_NORTH_WEST"), tr("SEAT_SOUTH_EAST")]
	for row in rows:
		for i in labels.size(): row.spawn.set_item_text(i, labels[i])

func set_opponents(count: int) -> void:
	_count = count + 1
	add_theme_constant_override("separation", 13 if _count <= 4 else 5)
	for i in rows.size():
		rows[i].row.visible = i < _count
		rows[i].row.custom_minimum_size.y = 46 if _count <= 4 else 34
	_update_seats()

func set_coalition(enabled: bool) -> void:
	for i in range(1, rows.size()):
		var team: OptionButton = rows[i].team
		team.select(0 if enabled else _teams[i] - 1)
		UITheme.set_button_disabled(team, enabled)

func _exchange(slot: int, index: int, field: String, values: Array) -> void:
	var other := values.find(slot)
	if other >= 0 and slot != RANDOM_SPAWN:
		values[other] = values[index]
		rows[other][field].select(values[other])
	values[index] = slot
	_update_seats()

func restore(saved: Array) -> void:
	var countries: Array = GameData.ALL_COUNTRIES
	for i in saved.size():
		var seat: Dictionary = saved[i]
		var row := rows[i]
		row.country.select(countries.size() if seat.country == "" else countries.find("俄罗斯" if seat.country == "苏联" else seat.country))
		if i: _teams[i] = seat.side if seat.side > 0 else i
		row.style.select(seat.style)
		if i: row.difficulty.select(DIFFICULTIES.find(seat.difficulty))
		_exchange(seat.spawn, i, "spawn", _spawns)
		row.spawn.select(seat.spawn)
		_exchange(seat.color, i, "color", _colors)
		row.color.select(seat.color)
	set_opponents(saved.size() - 1)

func resolved_seats() -> Array[Dictionary]:
	var result := seats.duplicate(true)
	var free := range(8)
	for seat in result: free.erase(seat.spawn)
	free.shuffle()
	for i in result.size():
		var seat: Dictionary = result[i]
		if i: seat.side = rows[i].team.selected + 1
		if seat.spawn == RANDOM_SPAWN: seat.spawn = free.pop_back()
		if seat.country == "":
			seat.country = GameData.ALL_COUNTRIES.pick_random()
			seat.faction = GameData.country_faction(seat.country)
	return result

func _update_seats() -> void:
	seats = []
	for i in _count:
		var row := rows[i]
		var country: String = row.country.get_selected_metadata() if row.country.selected < row.country.item_count - 1 else ""
		var faction := GameData.country_faction(country)
		row.country.tooltip_text = GameData.country_description(country) if country else tr("SEAT_RANDOM_HINT")
		row.crest.texture = SpriteAtlas.get_faction_crest(faction) if country else null
		row.crest.tooltip_text = GameData.FACTIONS[faction].desc if country else ""
		row.player.add_theme_color_override("font_color", GameData.COLORS[_colors[i]])
		seats.append({"country":country, "faction":faction, "side":_teams[i], "spawn":_spawns[i], "style":row.style.selected,
			"difficulty":DIFFICULTIES[row.difficulty.selected], "color":_colors[i]})
	changed.emit()
