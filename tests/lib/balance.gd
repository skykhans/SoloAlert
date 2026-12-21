extends RefCounted

const BalanceWorld := preload("res://tests/lib/balance_world.gd")
const STYLES := ["balanced", "rush", "defend", "economy", "armor", "air", "naval", "raid", "tech"]
const MILESTONES := ["first_unit", "combat", "tech", "expansion"]

static func terrain(id: String) -> String:
	if id in ["coral_sea", "polar_sound", "split_coast"]: return "sea"
	if id in ["tidal_bay", "twin_bridges"]: return "mixed"
	return "land"

# Each seed omits a different pair of countries. Rotate styles independently of seats.
static func fixture(map_index: int, series: int, swapped: bool, custom_seed := 0) -> Dictionary:
	var batch := series / STYLES.size()
	var seats := []
	for i in 8:
		var nation: String = GameData.ALL_COUNTRIES[(i + map_index + 2 * batch) % GameData.ALL_COUNTRIES.size()]
		var spawn := (i + 3 * map_index + batch + (4 if swapped else 0)) % 8
		seats.append({"side": i, "country": nation, "faction": GameData.country_faction(nation),
			"spawn": spawn, "style": (i + series) % STYLES.size()})
	return {"map": map_index, "round": series, "swap": swapped, "seats": seats,
		"seed": custom_seed if custom_seed else 3026 + map_index + batch * GameData.MAPS.size()}

static func schedule(first: int, last: int, series := -1, swapped := false, custom_seed := 0) -> Array:
	var games := []
	for m in range(first, last):
		if series >= 0:
			games.append(fixture(m, series, swapped, custom_seed))
		else:
			for r in (5 * STYLES.size()):
				games.append(fixture(m, r, false))
				games.append(fixture(m, r, true))
	return games

static func valid_schedule() -> bool:
	for m in GameData.MAPS.size():
		var games := schedule(m, m + 1)
		var seeds := {}
		var counts := {}
		for nation in GameData.ALL_COUNTRIES: counts[nation] = {}
		for i in range(0, games.size(), 2):
			var a: Dictionary = games[i]
			var b: Dictionary = games[i + 1]
			if a.seed != b.seed or a.swap or not b.swap: return false
			seeds[a.seed] = true
			var used := {}
			var countries := {}
			for t in 8:
				var seat: Dictionary = a.seats[t]
				if used.has(seat.spawn) or countries.has(seat.country): return false
				used[seat.spawn] = true
				countries[seat.country] = true
				counts[seat.country][seat.style] = counts[seat.country].get(seat.style, 0) + 2
				var other := seat.duplicate()
				other.spawn = (seat.spawn + 4) % 8
				if b.seats[t] != other: return false
		if seeds.size() != 5: return false
		for nation in counts:
			for style in SkirmishAI.Style.values():
				if counts[nation].get(style) != 8: return false
	return true

var groups := {}
var units := {}

static func outcome(ended: bool, sides: int, winner: int) -> String:
	if not ended: return "incomplete"
	if winner == BattleWorld.DRAW: return "draw"
	return "natural" if sides == 1 else "timeout"

func add_seat(key: String, result: String, won: bool, elapsed: float, events: Dictionary) -> void:
	if result == "incomplete": return
	if not groups.has(key):
		groups[key] = {"seats": 0, "natural": 0, "timeout": 0, "draw": 0, "time": 0.0, "destroyed": 0}
		for name in MILESTONES: groups[key][name] = {"count": 0, "total": 0.0}
	var row: Dictionary = groups[key]
	row.seats += 1
	row.time += elapsed
	row.destroyed += events.destroyed
	if won or result == "draw": row[result] += 1
	for name in MILESTONES:
		if events[name] < 0: continue
		row[name].count += 1
		row[name].total += events[name]

func record(world: BalanceWorld, series: int, swapped: bool) -> void:
	var map_id: String = world.match_config.map_id
	var kind := terrain(map_id)
	var sides := world.surviving_sides()
	var winner := world.leading_side(sides) if world.match_ended else BattleWorld.DRAW
	var result := outcome(world.match_ended, sides.size(), winner)
	for t in world.team_state:
		var seat: Dictionary = world.team_state[t]
		var data: Dictionary = world.metrics[t]
		var style: String = STYLES[seat.style]
		print("SEAT map=%s terrain=%s seed=%d round=%d swap=%s spawn=%d country=%s style=%s side=%d income=%d ore=%d kills=%d losses=%d bases=%d destroyed=%d first_unit=%.1f combat=%.1f tech=%.1f expansion=%.1f result=%s won=%s" % [
			map_id, kind, world.match_config.seed, series, swapped, world.match_config.seats[t].spawn, seat.country,
			style, seat.side, seat.stats.credits_earned, seat.stats.ore_delivered, seat.stats.units_killed,
			seat.stats.units_lost, world.remaining_bases(t), data.destroyed, data.first_unit, data.combat,
			data.tech, data.expansion, result, winner == seat.side])
		if result == "incomplete": continue
		for key in ["faction=" + seat.faction, "country=" + seat.country, "country=%s style=%s" % [seat.country, style],
				"terrain=" + kind, "terrain=%s country=%s" % [kind, seat.country], "terrain=%s faction=%s" % [kind, seat.faction]]:
			add_seat(key, result, seat.side == winner, world.elapsed_time, data)
		for id in data.produced:
			_unit_row(id).produced += data.produced[id]
		for id in data.by_unit:
			_unit_row(id).destroyed += data.by_unit[id]

func _unit_row(id: String) -> Dictionary:
	if not units.has(id): units[id] = {"produced": 0, "destroyed": 0}
	return units[id]

func report() -> void:
	for key in groups:
		var row: Dictionary = groups[key]
		var wins: int = row.natural + row.timeout
		var pct: float = 100.0 / row.seats
		var line := "SUMMARY %s seats=%d wins=%d natural=%d timeout=%d draws=%d win_rate=%.2f%% natural_rate=%.2f%% timeout_rate=%.2f%% avg_time=%.1f destroyed=%d" % [
			key, row.seats, wins, row.natural, row.timeout, row.draw, wins * pct, row.natural * pct, row.timeout * pct, row.time / row.seats, row.destroyed]
		for name in MILESTONES:
			var event: Dictionary = row[name]
			line += " %s_avg=%s %s_n=%d" % [name, "%.1f" % (event.total / event.count) if event.count else "NA", name, event.count]
		print(line)
	for id in units:
		var row: Dictionary = units[id]
		var cost := int(GameData.UNITS[id].cost)
		var produced_value: int = cost * row.produced
		print("UNIT id=%s cost=%d produced=%d production_value=%d destroyed=%d destroyed_per_cost=%s" % [
			id, cost, row.produced, produced_value, row.destroyed, "%.3f" % (float(row.destroyed) / produced_value) if produced_value else "NA"])
