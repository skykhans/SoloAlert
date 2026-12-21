class_name MatchOutcome
extends RefCounted
## Scoring, alliance totals, spectator transition, win/loss resolution, and match summary building.

static func score(stats: Dictionary) -> int:
	return int(stats.units_killed) * 40 + int(stats.buildings_destroyed) * 250 + int(stats.credits_earned) / 25

static func surviving_sides(world: BattleWorld) -> Dictionary:
	var bases := {}
	for t in world.team_state:
		var count := world.remaining_bases(t)
		if count > 0:
			var side := world.team_side(t)
			bases[side] = bases.get(side, 0) + count
	return bases

static func leading_side(world: BattleWorld, bases: Dictionary) -> int:
	var leader := BattleWorld.DRAW
	var high := -1
	var most_bases := 0
	for side in bases:
		var totals := {"units_killed": 0, "buildings_destroyed": 0, "credits_earned": 0}
		for t in world.team_state:
			if world.team_side(t) != side: continue
			for key in totals:
				totals[key] += int(world.team_state[t].stats[key])
		var points := score(totals)
		if points > high or (points == high and bases[side] > most_bases):
			high = points
			most_bases = bases[side]
			leader = side
		elif points == high and bases[side] == most_bases:
			leader = BattleWorld.DRAW
	return leader

static func check_win_loss(world: BattleWorld) -> void:
	if world.match_ended: return
	var bases := surviving_sides(world)
	var player_side := world.team_side(0)
	var timed := bases.size() > 1 and bases.has(player_side) and world.elapsed_time >= BattleWorld.MATCH_LIMIT
	if bases.size() > 1 and bases.has(player_side) and not timed:
		var out := world.remaining_bases(0) == 0 and world._team_units_ref(0).is_empty() and not world._team_buildings_ref(0).any(func(b): return not b.passengers.is_empty())
		if not out: world.spectating = false
		elif not world.spectating:
			world.spectating = true
			world._clear_selection()
			world.set_cursor_mode(BattleWorld.CursorMode.NORMAL)
			world.status_message.emit(TranslationServer.translate("BATTLE_SPECTATOR"), Color.SKY_BLUE)
		return
	var winner := leading_side(world, bases)
	var victory := winner == player_side
	var draw := timed and winner == BattleWorld.DRAW
	world.match_ended = true
	if not draw:
		var cue := "victory" if victory else "defeat"
		AudioSynth.play(cue + "_stinger")
		AudioSynth.play_eva(cue, true)
	world.report.sample(world, true)
	var summary := build_summary(world, victory)
	summary.timed = timed
	summary.draw = draw
	world.match_finished.emit(victory, summary)

static func sum_alliance_stats(world: BattleWorld, ally_with_player: bool) -> Dictionary:
	var totals := {"units_built": 0, "units_lost": 0, "units_killed": 0, "buildings_built": 0, "buildings_destroyed": 0, "credits_earned": 0, "ore_delivered": 0, "ore_bonus": 0}
	for t in world.team_state:
		if world.allied(GameData.Team.PLAYER, t) != ally_with_player:
			continue
		var st: Dictionary = world.team_state[t].get("stats", {})
		for k: String in totals:
			totals[k] = int(totals[k]) + int(st.get(k, 0))
	return totals

static func build_summary(world: BattleWorld, victory: bool) -> Dictionary:
	var standings := []
	for t in world.team_state:
		var stats: Dictionary = world.team_state[t].stats
		standings.append({"seat": t, "side": world.team_side(t), "country": world.team_state[t].country, "color": world.color_index(t),
			"eliminated": world.team_state[t].get("eliminated", false), "points": score(stats), "stats": stats})
	standings.sort_custom(func(a, b): return a.points > b.points if a.points != b.points else a.seat < b.seat)
	return {
		"standings": standings,
		"victory": victory,
		"elapsed": world.elapsed_time,
		"player_stats": world.team_state[GameData.Team.PLAYER]["stats"],
		"enemy_stats": world.team_state[GameData.Team.ENEMY]["stats"] if world.team_state.has(GameData.Team.ENEMY) else sum_alliance_stats(world, false),
		"ally_stats": sum_alliance_stats(world, true),
		"opponent_stats": sum_alliance_stats(world, false),
	}
