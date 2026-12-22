extends RefCounted

const Validation := preload("res://scripts/world/systems/snapshot_validation.gd")
const OLD_LABS := {"chrono_legion":"allied", "psion":"soviet", "sky_trooper":"allied", "tesla_trooper":"soviet"}
const V11_PRICES := {
	"wall":60, "service":650, "dock":750, "airfield":950, "joint_command":800, "guard_post":450,
	"missile_battery":1150, "air_base":950, "power_plant":300, "nuclear_reactor":850, "refinery":1200,
	"barracks":500, "war_factory":1400, "radar":800, "tech_center":1600, "spy_satellite":950,
	"ore_purifier":1600, "shroud_generator":950, "sensor":800, "cloning_center":1600, "pillbox":400,
	"sentry_gun":420, "patriot":650, "flak_cannon":600, "grand_cannon":1100, "prism_tower":1100,
	"tesla_coil":1100, "weather_controller":2200, "df5c":2200, "nuclear_silo":2200, "chronosphere":1800,
	"iron_curtain":1800, "aa_cruiser":1100, "submarine":1000, "carrier":1800, "type022":520,
	"type055":1550, "hainan":1600, "missile_ship":1650, "ferry":780, "cutter":650,
}

# Only common equipment and native Chinese designs change origin. Existing
# Russian-only equipment stays in the field, and the queue recheck refunds lost access.
static func _china_origin(record: Dictionary, catalog: Dictionary) -> void:
	var id: String = record.id
	if id in ["spy", "carrier", "submarine", "kirov", "spy_satellite", "nuclear_reactor"]:
		record.faction = "china"
	elif record.get("faction") == "soviet":
		if id == "radar": record.id = "joint_command"
		if catalog.get(record.id, {}).get("faction") in ["both", "china"]: record.faction = "china"

static func _migrate_countries(data: Dictionary, snapshot: Dictionary) -> void:
	var seats: Array = data.get("config", {}).get("seats", [])
	var china := []
	for key in data.team_state:
		var state: Dictionary = data.team_state[key]
		var team := int(key)
		var seat: Dictionary = seats[team] if team < seats.size() and seats[team] is Dictionary else {}
		if state.get("country") == "苏联": state.country = "俄罗斯"
		if seat.get("country") == "苏联": seat.country = "俄罗斯"
		if state.get("country") != "中国" or state.faction != "soviet": continue
		china.append(team)
		state.faction = "china"
		if seat.get("faction") == "soviet": seat.faction = "china"
		for track in GameData.TRACKS:
			var catalog := GameData.BUILDINGS if track in GameData.STRUCTURE_TRACKS else GameData.UNITS
			for entry in state.queues[track]:
				if entry is Dictionary and entry.get("id") is String: _china_origin(entry, catalog)
			if track in GameData.STRUCTURE_TRACKS and state.get("ready_" + track, "") != "":
				var source: String = GameData.READY_ORIGIN[track]
				var ready := {"id":state["ready_" + track], "faction":state.get(source, "soviet")}
				_china_origin(ready, catalog)
				state["ready_" + track] = ready.id
				state[source] = ready.faction
	if china.is_empty(): return
	var entities: Array = data.buildings + data.units
	for i in entities.size():
		var entity: Dictionary = entities[i]
		var extra: Dictionary = snapshot.entities[i] if not snapshot.is_empty() else {}
		if int(extra.get("original_team", entity.team)) not in china: continue
		_china_origin(entity, GameData.BUILDINGS if i < data.buildings.size() else GameData.UNITS)
		for rider in extra.get("passengers", []): _china_origin(rider, GameData.UNITS)

# Upgrade in memory, keeping entity indices stable for orders, groups and projectiles.
static func migrate(data: Dictionary, snapshot: Dictionary) -> int:
	if data.version < 7:
		# Keep deployed spies. Production rechecks the new barracks origin and refunds unavailable orders.
		for unit in data.units:
			if unit is Dictionary and unit.get("id") == "spy": unit.faction = "allied"
		for entity in snapshot.get("entities", []):
			for rider in entity.passengers:
				if rider.id == "spy": rider.faction = "allied"
	for i in data.buildings.size():
		var building: Dictionary = data.buildings[i]
		if not snapshot.is_empty():
			building.faction = snapshot.entities[i].get("orig_faction", building.faction)
		if building.id == "institute" and int(building.team) == GameData.Team.NEUTRAL:
			building.id = "outpost"
	var returned := 0
	for key in data.team_state:
		var state: Dictionary = data.team_state[key]
		if data.version < 7 and state.get("queues") is Dictionary and state.queues.get("infantry") is Array:
			for entry in state.queues.infantry:
				if entry is Dictionary and entry.get("id") == "spy": entry.faction = "allied"
		for field in ["tech", "research", "research_time"]:
			state.erase(field)
		if not state.has("training_sites"): state.training_sites = []
		for timer in ["blackout", "radar_jam"]:
			if not state.has(timer): state[timer] = 0.0
		if data.version < 4:
			state.power_timers = {}
			var active := {}
			for b in data.buildings:
				if int(b.team) != int(key) or b.id not in GameData.POWER_COOLDOWNS: continue
				var slot := "superweapon" if GameData.BUILDINGS[b.id].has("superweapon") else "support"
				if slot not in active or GameData.BUILDINGS[b.id].faction == state.faction: active[slot] = b.id
			for slot in ["superweapon", "support"]:
				if slot in active:
					var id: String = active[slot]
					state.power_timers[id] = 0.0 if state.get(slot + "_ready", false) else state.get(slot + "_timer", GameData.POWER_COOLDOWNS[id])
				state.erase(slot + "_ready")
				state.erase(slot + "_timer")
		if data.version < 5 and not state.has("ready_defense"):
			if not state.get("ready_building") is String or not state.get("queues") is Dictionary: return -1
			state.ready_defense = ""
			if GameData.production_track(state.ready_building) == "defense":
				state.ready_defense = state.ready_building
				state.ready_building = ""
				if state.has("ready_faction"):
					state.defense_faction = state.ready_faction
					state.erase("ready_faction")
			for track in ["defense", "air", "naval"]: state.queues[track] = []
			for old in ["building", "vehicle"]:
				if not state.queues.get(old) is Array: return -1
				var entries: Array = state.queues[old]
				state.queues[old] = []
				for entry in entries:
					if not entry is Dictionary or not entry.get("id") is String: return -1
					var track := GameData.production_track(entry.id)
					state.queues[track if track in ["defense", "air", "naval"] else old].append(entry)
		if data.version >= 3:
			if data.version < 6 and not _migrate_plans(state): return -1
			continue
		state.stolen_plans = []
		# Keep existing two-tile stations in place. The new airfield needs a larger footprint.
		var refund := 0
		if state.ready_building == "radar" and state.get("ready_faction", state.faction) == "allied":
			refund = GameData.BUILDINGS.radar.cost
			state.ready_building = ""
			state.erase("ready_faction")
		var queue: Array = state.queues.building
		if not queue.is_empty() and queue[0].id == "radar" and queue[0].get("faction", state.faction) == "allied":
			if queue[0].paid >= 0 and queue[0].paid <= GameData.BUILDINGS.radar.cost:
				refund += int(queue.pop_front().paid)
		state.credits += refund
		if int(key) == GameData.Team.PLAYER: returned = refund
	if data.version < 8: _migrate_countries(data, snapshot)
	if data.version < 11:
		for unit in data.units:
			if not unit is Dictionary or unit.get("id") != "kirov": continue
			var owner: Dictionary = data.team_state.get(str(unit.get("team")), {})
			if unit.get("faction", owner.get("faction")) == "china": unit.id = "h6k"
		for state in data.team_state.values():
			if not state.get("queues") is Dictionary or not state.queues.get("air") is Array: return -1
			for order in state.queues.air:
				if order is Dictionary and order.get("id") == "kirov" and order.get("faction", state.get("faction")) == "china": order.id = "h6k"
	if data.version < 12:
		for state in data.team_state.values():
			for track in ["building", "defense", "naval"]:
				if not state.queues.get(track) is Array: return -1
				for order in state.queues[track]:
					if not order is Dictionary or order.get("id") not in V11_PRICES: continue
					if order.get("cost") != V11_PRICES[order.id]: continue
					if not Validation._finite_number(order.get("paid")) or order.paid < 0 or order.paid > order.cost: return -1
					# Preserve the amount actually spent, including the refund on cancellation.
					order.cost = GameData.UNITS[order.id].cost if order.id in GameData.UNITS else GameData.BUILDINGS[order.id].cost
					order.progress = float(order.paid) / order.cost
	return returned

static func upgrade_health(data: Dictionary, snapshot: Dictionary) -> void:
	var all_types: bool = data.version < 9
	for site in data.buildings:
		if all_types or site.id == "grand_cannon": _upgrade_health(site, GameData.BUILDINGS[site.id])
	_upgrade_units(data.units, all_types)
	for state in snapshot.get("entities", []):
		_upgrade_units(state.passengers, all_types)
		if data.version < 9 and state.has("parasite_hp"): state.parasite_hp *= GameData.HEALTH_SCALE
	if data.version >= 9: return
	for shot in snapshot.get("projectiles", []):
		if shot.has("plane_hp"): shot.plane_hp *= GameData.UNITS.carrier.plane_hp / 75.0
	for bridge in data.get("bridges", []): bridge.hp *= GameData.HEALTH_SCALE

static func _upgrade_units(units: Array, all_types: bool) -> void:
	for unit in units:
		var item: Dictionary = GameData.UNITS[unit.id]
		if all_types or item.has("country"): _upgrade_health(unit, item)
		if unit.has("passengers"): _upgrade_units(unit.passengers, all_types)

static func _upgrade_health(record: Dictionary, item: Dictionary) -> void:
	if record.get("max_hp", 0) <= 0: return
	var rank := int(record.get("vet_rank", record.get("rank", 0)))
	var base := roundi(item.hp * GameData.HEALTH_SCALE)
	var maximum := roundi(base * (1.55 if rank >= 2 else 1.25 if rank == 1 else 1.0))
	record.hp = maximum * float(record.get("hp", record.max_hp)) / record.max_hp
	record.max_hp = maximum

static func _migrate_plans(state: Dictionary) -> bool:
	if not state.get("stolen_plans") is Array or state.get("faction") not in GameData.LAB_BLUEPRINTS: return false
	if not state.get("queues") is Dictionary or not state.queues.get("infantry") is Array: return false
	var replacements := {}
	var plans := []
	for id in state.stolen_plans:
		if id not in OLD_LABS or id in replacements: return false
		if state.faction == "allied" and id in ["sky_trooper", "tesla_trooper"]: return false
		var next: String = GameData.LAB_BLUEPRINTS[state.faction][OLD_LABS[id]]
		replacements[id] = next
		if next not in plans: plans.append(next)
	state.stolen_plans = plans
	for entry in state.queues.infantry:
		if not entry is Dictionary or not entry.get("id") is String: return false
		if entry.id not in replacements: continue
		var old: Dictionary = GameData.UNITS[entry.id]
		var unit: Dictionary = GameData.UNITS[replacements[entry.id]]
		if entry.get("cost") != old.cost or entry.get("duration") != old.build_time: return false
		if not Validation._finite_number(entry.get("paid")) or entry.paid < 0 or entry.paid > old.cost: return false
		# Early Soviet saves could use the more expensive Allied plans.
		if old.cost != unit.cost:
			if not Validation._finite_number(state.get("credits")): return false
			var paid := floori(float(entry.paid) * unit.cost / old.cost)
			state.credits += entry.paid - paid
			entry.paid = paid
		entry.id = unit.id
		entry.faction = state.faction
		entry.cost = unit.cost
		entry.duration = unit.build_time
	return true
