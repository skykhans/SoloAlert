extends AcceptDialog

const GROUPS := {"building":"CMD_BUILDINGS", "defense":"CMD_DEFENSE", "infantry":"CMD_INFANTRY",
	"vehicle":"BUILD_GROUP_LAND", "air":"BUILD_GROUP_AIR", "naval":"BUILD_GROUP_NAVAL", "foreign":"TECH_FOREIGN"}

var countries := OptionButton.new()
var catalog := Tree.new()
var details := RichTextLabel.new()
var country: String
var faction: String

func open(parent: Control, selected_country: String) -> void:
	title = tr("TECH_TITLE")
	ok_button_text = tr("TECH_CLOSE")
	process_mode = Node.PROCESS_MODE_ALWAYS
	UITheme.attach_dialog(parent, self)
	visibility_changed.connect(func():
		if not visible: queue_free()
	)
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 20)
	add_child(columns)
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(272, 482)
	columns.add_child(left)
	for nation in GameData.ALL_COUNTRIES:
		countries.add_item(GameData.FACTIONS[GameData.country_faction(nation)].short_name + " · " + nation)
		if nation == selected_country: countries.select(countries.item_count - 1)
	countries.item_selected.connect(_populate)
	left.add_child(countries)
	catalog.hide_root = true
	catalog.size_flags_vertical = Control.SIZE_EXPAND_FILL
	catalog.item_selected.connect(func(): _describe(catalog.get_selected().get_metadata(0)))
	left.add_child(catalog)
	details.custom_minimum_size.x = 440
	details.bbcode_enabled = true
	details.add_theme_font_size_override("normal_font_size", 17)
	details.add_theme_constant_override("line_separation", 6)
	columns.add_child(details)
	_populate(countries.selected)
	popup_centered()

func _populate(index: int) -> void:
	country = GameData.ALL_COUNTRIES[index]
	faction = GameData.country_faction(country)
	catalog.clear()
	var root := catalog.create_item()
	var groups := {}
	for track in GROUPS:
		var group := catalog.create_item(root)
		group.set_text(0, tr(GROUPS[track]))
		group.set_custom_color(0, Color("ffce80"))
		group.set_selectable(0, false)
		groups[track] = group
	var yard := catalog.create_item(groups.building)
	yard.set_text(0, GameData.BUILDINGS.con_yard.name)
	yard.set_metadata(0, GameData.BUILDINGS.con_yard)
	for item in GameData.BUILDINGS.values() + GameData.UNITS.values():
		if item.tab in ["neutral", "none"] or not GameData.country_allows(item, country): continue
		var track := GameData.production_track(item.id)
		var origin := GameData.producer_faction(item, country)
		if item.get("requires_plan", false):
			if item.id not in GameData.LAB_BLUEPRINTS[faction].values(): continue
		elif origin not in [faction, "both"]:
			track = "foreign"
		var variant := GameData.faction_item(item, faction if origin == "both" else origin, country)
		var entry := catalog.create_item(groups[track])
		entry.set_text(0, variant.name)
		entry.set_metadata(0, variant)
	yard.select(0)
	catalog.scroll_to_item(groups.building)

# Resolve shared technology tags to the selected country's actual buildings.
func _collect(item: Dictionary, path: Array[String], captured: String) -> void:
	var producer := GameData.producer_for(item)
	var requirements: Array = item.requires.duplicate()
	if producer not in requirements: requirements.push_front(producer)
	for tag in requirements:
		var id: String = GameData.FACTIONS[faction].radar if tag == "radar" else tag
		if id in path: continue
		if id != "con_yard" and id != captured: _collect(GameData.BUILDINGS[id], path, captured)
		path.append(id)

func _describe(item: Dictionary) -> void:
	var heading := "[font_size=24][color=#ffce80]%s[/color][/font_size]" % item.name
	details.scroll_to_line(0)
	if item.id == "con_yard":
		details.text = heading + "\n\n" + item.desc + "\n\n" + tr("GAME_DEPLOY_HINT") + "\n\n" + tr("TECH_BROWSE")
		return
	var plan: bool = item.get("requires_plan", false)
	var source: Dictionary = GameData.UNITS.spy if plan else item
	var origin := GameData.producer_faction(source, country)
	var producer := GameData.producer_for(source)
	var path: Array[String] = []
	var captured := producer if origin not in ["both", faction] else ""
	_collect(source, path, captured)
	var lines := PackedStringArray()
	lines.append(heading)
	lines.append(tr("TECH_COST") % [item.cost, item.build_time])
	lines.append(item.desc)
	lines.append("\n[color=#83d8ff]%s[/color]" % tr("TECH_PATH"))
	for i in path.size():
		var id := path[i]
		var name: String = GameData.faction_item(GameData.BUILDINGS[id], faction, country).name
		if id == captured:
			name = tr("TECH_CAPTURE") % [GameData.FACTIONS[origin].short_name, GameData.BUILDINGS[id].name]
		lines.append("  %02d    %s" % [i + 1, name])
	if plan:
		var target: String = GameData.LAB_BLUEPRINTS[faction].find_key(item.id)
		var spy := GameData.faction_item(source, origin, country)
		lines.append(tr("TECH_PLAN") % [spy.name, GameData.FACTIONS[target].short_name])
	else:
		var fac := faction if origin == "both" else origin
		lines.append("\n[color=#89ffd2]%s[/color]" % (tr("TECH_PRODUCER") % GameData.faction_item(GameData.BUILDINGS[producer], fac, country).name))
	if item.id == "dock" or "dock" in path: lines.append(tr("TECH_DOCK"))
	if item.id in GameData.FIGHTERS: lines.append(tr("TECH_AIR"))
	if item.id in GameData.POWER_COOLDOWNS: lines.append(tr("TECH_SUPER"))
	details.text = "\n".join(lines)
