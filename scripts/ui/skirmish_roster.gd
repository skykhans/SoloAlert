extends VBoxContainer
## Inline roster. Hidden seats retain their choices when the opponent count changes.

signal changed

const SPAWNS := ["西南", "东北", "西北", "东南", "西侧", "东侧", "北侧", "南侧"]
const WIDTHS := [80, 204, 84, 128, 94]
var rows: Array[Dictionary] = []
var seats: Array[Dictionary] = []
var _spawns := range(8)
var _count := 2

func _ready() -> void:
	var header := HBoxContainer.new()
	add_child(header)
	for text in ["指挥官", "阵营与国家", "队伍", "出生点", "战术"]:
		var title := Label.new()
		title.text = text
		title.custom_minimum_size.x = WIDTHS[header.get_child_count()]
		title.add_theme_color_override("font_color", Color("e6c38a"))
		header.add_child(title)
	var countries: Array = GameData.COUNTRIES.allied + GameData.COUNTRIES.soviet
	var names := countries.map(func(c): return ("盟军 · " if c in GameData.COUNTRIES.allied else "苏军 · ") + c)
	for i in 8:
		var row := HBoxContainer.new()
		add_child(row)
		var player := Label.new()
		player.custom_minimum_size.x = WIDTHS[0]
		player.text = "玩家" if i == 0 else "电脑 %d" % i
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
		var country := _options(nation, names, countries.find(initial), 0)
		country.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for j in countries.size():
			country.set_item_metadata(j, countries[j])
			country.get_popup().set_item_tooltip(j, GameData.country_description(countries[j]))
		var team := _options(row, ["1", "2", "3", "4", "5", "6", "7", "8"], i, WIDTHS[2])
		team.tooltip_text = "同队共享视野和胜负"
		var spawn := _options(row, SPAWNS, i, WIDTHS[3])
		spawn.tooltip_text = "选择已占用的出生点可交换位置"
		var style := _options(row, ["均衡", "快攻", "防守"] if i else ["手动"], i % 3 if i > 1 else 0, WIDTHS[4])
		style.disabled = i == 0
		rows.append({"row":row, "crest":crest, "country":country, "team":team, "spawn":spawn, "style":style})
		for option in [country, team, style]:
			option.item_selected.connect(func(_index): _update_seats())
		spawn.item_selected.connect(_swap_spawn.bind(i))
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
	var labels := SPAWNS
	match map_id:
		"polar_sound": labels = ["西南", "东北", "西北", "东南", "西岸偏南", "东岸偏北", "西岸偏北", "东岸偏南"]
		"split_coast", "tidal_bay": labels = ["西南", "东北", "西北", "东南", "南岸偏西", "北岸偏东", "北岸偏西", "南岸偏东"]
	for row in rows:
		for i in labels.size(): row.spawn.set_item_text(i, labels[i])

func set_opponents(count: int) -> void:
	_count = count + 1
	add_theme_constant_override("separation", 13 if _count <= 4 else 5)
	for i in rows.size():
		rows[i].row.visible = i < _count
		rows[i].row.custom_minimum_size.y = 46 if _count <= 4 else 34
	_update_seats()

func _swap_spawn(slot: int, index: int) -> void:
	var other := _spawns.find(slot)
	_spawns[other] = _spawns[index]
	_spawns[index] = slot
	rows[other].spawn.select(_spawns[other])
	_update_seats()

func _update_seats() -> void:
	seats = []
	for i in _count:
		var row := rows[i]
		var country: String = row.country.get_selected_metadata()
		var faction := "allied" if country in GameData.COUNTRIES.allied else "soviet"
		row.country.tooltip_text = GameData.country_description(country)
		row.crest.texture = SpriteAtlas.get_faction_crest(faction)
		row.crest.tooltip_text = GameData.FACTIONS[faction].desc
		seats.append({"country":country, "faction":faction, "side":row.team.selected, "spawn":_spawns[i], "style":row.style.selected})
	changed.emit()
