extends AcceptDialog

signal configured(seats: Array)
const SPAWNS := ["西南", "东北", "西北", "东南", "西侧", "东侧", "北侧", "南侧"]
var map_id: String
var seats: Array = []
var rows := []
var count := OptionButton.new()
var warning := Label.new()

func _options(parent: Control, items: Array, selected: int) -> OptionButton:
	var box := OptionButton.new()
	for item in items:
		box.add_item(str(item))
	box.select(selected)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	box.item_selected.connect(func(_index): validate())
	return box

func _ready() -> void:
	title = "参战设置"
	ok_button_text = "确认部署"
	add_cancel_button("取消")
	UITheme.style_primary_cta(get_ok_button())
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 10)
	add_child(list)
	for n in range(2, 9): count.add_item("1 名玩家 + %d 名电脑" % (n - 1))
	count.select(seats.size() - 2)
	count.custom_minimum_size.y = 38
	count.item_selected.connect(func(_index):
		validate()
		reset_size()
		move_to_center()
	)
	list.add_child(count)
	var labels := SPAWNS.duplicate()
	match map_id:
		"polar_sound": labels = ["西南", "东北", "西北", "东南", "西岸偏南", "东岸偏北", "西岸偏北", "东岸偏南"]
		"split_coast", "tidal_bay": labels = ["西南", "东北", "西北", "东南", "南岸偏西", "北岸偏东", "北岸偏西", "南岸偏东"]
	var countries: Array = GameData.COUNTRIES.allied + GameData.COUNTRIES.soviet
	var names := countries.map(func(c): return ("盟军 · " if c in GameData.COUNTRIES.allied else "苏军 · ") + c)
	var unused := countries.duplicate()
	for seat in seats: unused.erase(seat.get("country", GameData.COUNTRIES[seat.faction][0]))
	for i in 8:
		var seat: Dictionary
		if i < seats.size():
			seat = seats[i]
		else:
			var country: String = unused.pop_front() if i % 2 == 0 else unused.pop_back()
			seat = {"country":country, "side":i, "spawn":i, "style":i % 3}
		var row := HBoxContainer.new()
		row.custom_minimum_size = Vector2(620, 38)
		list.add_child(row)
		var label := Label.new()
		label.custom_minimum_size.x = 85
		label.text = "玩家" if i == 0 else "电脑 %d" % i
		label.add_theme_color_override("font_color", GameData.COLORS[i])
		row.add_child(label)
		var selected: String = seat.country if seat.has("country") else GameData.COUNTRIES[seat.faction][0]
		var selector := _options(row, names, countries.find(selected))
		for j in countries.size():
			selector.get_popup().set_item_tooltip(j, GameData.country_description(countries[j]))
		_options(row, ["队伍 1", "队伍 2", "队伍 3", "队伍 4", "队伍 5", "队伍 6", "队伍 7", "队伍 8"], seat.side)
		_options(row, labels, seat.spawn)
		_options(row, ["均衡", "快攻", "防守"] if i > 0 else ["手动"], seat.style).disabled = i == 0
		rows.append(row)
	list.add_child(warning)
	confirmed.connect(func(): configured.emit(seats))
	visibility_changed.connect(func():
		if not visible: queue_free()
	)
	validate()

func validate() -> void:
	seats = []
	var taken := {}
	var sides := {}
	for i in rows.size():
		var row: HBoxContainer = rows[i]
		row.visible = i < count.selected + 2
		if not row.visible: continue
		var slot: int = row.get_child(3).selected
		var side: int = row.get_child(2).selected
		taken[slot] = true
		sides[side] = true
		var country: String = (GameData.COUNTRIES.allied + GameData.COUNTRIES.soviet)[row.get_child(1).selected]
		row.get_child(1).tooltip_text = GameData.country_description(country)
		seats.append({"country":country, "faction": "allied" if country in GameData.COUNTRIES.allied else "soviet", "side": side, "spawn": slot, "style": row.get_child(4).selected})
	warning.text = "同队共享视野和胜负，各自成队即为自由混战"
	if taken.size() != seats.size(): warning.text = "出生点有重复，请调整"
	elif sides.size() < 2: warning.text = "至少需要两个队伍"
	get_ok_button().disabled = taken.size() != seats.size() or sides.size() < 2
