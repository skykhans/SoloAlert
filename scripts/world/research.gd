extends RefCounted

const TECH := {
	"ore": ["高效精炼", "矿车交付收入增加25%", 800, "refinery"],
	"march": ["协同行进", "机动速度提升15%", 650, "barracks"],
	"optics": ["蓝鹰光学", "视野扩大两格", 1000, "tech_center"],
	"recovery": ["红星整备", "地面车辆每秒恢复4点耐久", 1000, "tech_center"]
}

static func options(world: BattleWorld, t: int) -> Array:
	return ["ore", "march", "optics" if world.get_team_faction(t) == "allied" else "recovery"]

static func available(world: BattleWorld, t: int, id: String) -> bool:
	var state: Dictionary = world.team_state[t]
	return id in options(world,t) and not state.tech.has(id) and state.research == "" and world.has_building_type(t, TECH[id][3]) and world.get_credits(t) >= TECH[id][2]

static func start(world: BattleWorld, t: int, id: String) -> bool:
	if not available(world, t, id): return false
	world.spend_credits(t, TECH[id][2])
	world.team_state[t].research = id
	world.team_state[t].research_time = 30.0
	return true

static func tick(world: BattleWorld, delta: float) -> void:
	for t in world.team_state:
		var state: Dictionary = world.team_state[t]
		var id: String = state.research
		if id == "" or not world.has_sufficient_power(t) or not world.has_building_type(t, TECH[id][3]): continue
		state.research_time -= delta * (2.0 if world.has_building_type(t, "institute") else 1.0)
		if state.research_time <= 0.0:
			state.tech.append(id)
			state.research = ""
			if t == 0: world.status_message.emit("研发完成 · " + TECH[id][0], Color.SKY_BLUE)

static func menu(parent: Control, world: BattleWorld) -> void:
	var dialog := AcceptDialog.new()
	dialog.title = "科技研发 · 供电充足时用时 30 秒"
	dialog.ok_button_text = "关闭"
	parent.add_child(dialog)
	var list := VBoxContainer.new()
	dialog.add_child(list)
	for id in options(world, 0):
		var entry: Array = TECH[id]
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(530, 56)
		btn.disabled = not available(world, 0, id)
		var cost := "$%d · 需要%s" % [entry[2], GameData.BUILDINGS[entry[3]].name]
		if id in world.team_state[0].tech: cost = "已研发"
		elif id == world.team_state[0].research: cost = "研发中"
		btn.text = "%s   %s    %s" % [entry[0], entry[1], cost]
		btn.pressed.connect(func():
			if start(world, 0, id): dialog.hide()
		)
		list.add_child(btn)
	dialog.visibility_changed.connect(func():
		if not dialog.visible: dialog.queue_free()
	)
	dialog.popup_centered()
