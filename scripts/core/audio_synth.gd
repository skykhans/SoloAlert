extends Node
## Procedural 16-bit PCM retro RTS sound synthesizer, bus-managed mixer, spatial SFX, and Chinese EVA voice announcer.

const MIX_RATE: int = 22050
const INV_MIX_RATE: float = 1.0 / 22050.0
const POOL_SIZE: int = 16
const UI_POOL_SIZE: int = 4
const MAX_AUDIBLE_DIST: float = 2100.0
const FULL_VOL_DIST: float = 720.0

const _UI_SFX := {
	"click": true, "tab": true, "select": true, "move": true, "attack": true,
	"ready": true, "sell": true, "low_power": true, "radar_on": true, "alert": true,
	"victory_stinger": true, "defeat_stinger": true,
}

const _MIN_GAPS := {
	"bullet": 55, "cannon": 70, "explosion": 70, "tesla": 70, "prism": 70, "rocket": 60,
	"low_power": 250, "alert": 250, "ready": 250, "repair": 180,
}

const _EVA_COOLDOWNS := {
	"base_under_attack": 12000,
	"low_power": 10000,
	"insufficient_funds": 5000,
	"unit_ready": 1800,
	"construction_complete": 1800,
	"unit_promoted": 3500,
	"building_captured": 2500,
	"radar_online": 4000,
	"reinforcements": 3000,
	"superweapon_ready": 3000,
}

const _EVA_DIR := "res://audio/eva/"

var _streams: Dictionary = {}
var _voice_dir := ""
var _command_pitch := 1.0
var _eva_streams: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _ui_players: Array[AudioStreamPlayer] = []
var _eva_player: AudioStreamPlayer
var ambience := preload("res://scripts/core/terrain_ambience.gd").new()
var _sfx_cursor: int = 0
var _ui_cursor: int = 0
var _eva_pending: String = ""
var _last_played_msec: Dictionary = {}
var _last_eva_msec: Dictionary = {}

var muted: bool = false
var eva_enabled: bool = true
var _sfx_enabled := true

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_buses()
	add_child(ambience)
	for i in range(POOL_SIZE):
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		add_child(p)
		_players.append(p)
	for i in range(UI_POOL_SIZE):
		var up := AudioStreamPlayer.new()
		up.bus = "UI"
		add_child(up)
		_ui_players.append(up)
	_eva_player = AudioStreamPlayer.new()
	_eva_player.bus = "EVA"
	_eva_player.finished.connect(_on_eva_finished)
	add_child(_eva_player)

func _setup_buses() -> void:
	var master_idx := AudioServer.get_bus_index("Master")
	if master_idx >= 0:
		AudioServer.set_bus_volume_db(master_idx, -4.0)
		var has_limiter := false
		for i in range(AudioServer.get_bus_effect_count(master_idx)):
			if AudioServer.get_bus_effect(master_idx, i) is AudioEffectLimiter:
				has_limiter = true
				break
		if not has_limiter:
			var limiter := AudioEffectLimiter.new()
			limiter.ceiling_db = -0.5
			limiter.threshold_db = -2.5
			AudioServer.add_bus_effect(master_idx, limiter)
	for bus_name in ["SFX", "UI", "EVA"]:
		if AudioServer.get_bus_index(bus_name) < 0:
			var idx := AudioServer.bus_count
			AudioServer.add_bus(idx)
			AudioServer.set_bus_name(idx, bus_name)
			AudioServer.set_bus_send(idx, "Master")

func set_channel_volumes(sfx: float, eva: float) -> void:
	if _sfx_enabled and sfx == 0.0:
		_stop_effects()
	_sfx_enabled = sfx > 0.0
	eva_enabled = eva > 0.0
	if not eva_enabled: _stop_speech()
	for bus in ["SFX", "UI", "EVA"]:
		var idx := AudioServer.get_bus_index(bus)
		var level := eva if bus == "EVA" else sfx
		AudioServer.set_bus_mute(idx, level == 0.0)
		if level > 0.0:
			AudioServer.set_bus_volume_db(idx, linear_to_db(level) + (1.0 if bus == "EVA" else 0.0))

func _exit_tree() -> void:
	if is_instance_valid(_eva_player):
		_eva_player.stop()
		_eva_player.stream = null
	for p in _players:
		if is_instance_valid(p):
			p.stop()
			p.stream = null
	for up in _ui_players:
		if is_instance_valid(up):
			up.stop()
			up.stream = null
	_players.clear()
	_ui_players.clear()
	_streams.clear()
	_eva_streams.clear()

func set_muted(value: bool) -> void:
	muted = value
	AudioServer.set_bus_mute(AudioServer.get_bus_index("Master"), muted)
	if muted:
		_stop_effects()
		_stop_speech()

func _stop_speech() -> void:
	_eva_pending = ""
	_eva_player.stop()

func _stop_effects() -> void:
	ambience.stop()
	for p in _players:
		p.stop()
	for up in _ui_players:
		up.stop()

func stop_battle_audio() -> void:
	_command_pitch = 1.0
	ambience.stop()
	_stop_speech()

func update_ambience(world: BattleWorld) -> void:
	if muted or not _sfx_enabled: return
	var cam := world.camera
	var center := cam.position - Vector2.RIGHT * (RTSCamera.SIDEBAR_WIDTH * 0.5 / cam.zoom.x)
	var industrial := ""
	for site in world._team_buildings_ref(GameData.Team.PLAYER):
		if site.entity_id in ["war_factory", "refinery", "power_plant", "nuclear_reactor"] and site.position.distance_squared_to(center) < 192.0 * 192.0:
			industrial = site.faction
			break
	ambience.sample(world.battle_map, center, industrial)

func play(sfx_id: String, volume_offset_db: float = 0.0, pitch_jitter: float = 0.05, pitch := 1.0) -> void:
	if muted or not _sfx_enabled:
		return
	var stream := _ensure_stream(sfx_id)
	if stream == null:
		return
	var now: int = Time.get_ticks_msec()
	var min_gap: int = _MIN_GAPS.get(sfx_id, 45)
	if _last_played_msec.has(sfx_id) and (now - int(_last_played_msec[sfx_id])) < min_gap:
		return
	_last_played_msec[sfx_id] = now

	var is_ui: bool = _UI_SFX.has(sfx_id)
	if is_ui: pitch *= _command_pitch
	var player: AudioStreamPlayer = _acquire_ui_player() if is_ui else _acquire_player()
	if player == null:
		return
	player.stream = stream
	player.volume_db = volume_offset_db
	player.pitch_scale = pitch * (randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter) if pitch_jitter > 0.0 else 1.0)
	player.play()

func play_at(world: Node, sfx_id: String, world_pos: Vector2, volume_offset_db: float = 0.0, pitch_jitter: float = 0.05, ignore_fog: bool = false, pitch := 1.0) -> void:
	if muted or not _sfx_enabled:
		return
	var atten_db: float = 0.0
	if world != null:
		if not ignore_fog and world.fog_of_war != null and not world.fog_of_war.is_world_visible(world_pos):
			return
		if world.camera != null:
			var dist: float = world.camera.position.distance_to(world_pos)
			if dist > MAX_AUDIBLE_DIST:
				return
			if dist > FULL_VOL_DIST:
				var t := clampf((dist - FULL_VOL_DIST) / (MAX_AUDIBLE_DIST - FULL_VOL_DIST), 0.0, 1.0)
				atten_db = lerpf(0.0, -18.0, t)
	play(sfx_id, volume_offset_db + atten_db, pitch_jitter, pitch)

func play_eva(cue_id: String, urgent: bool = false) -> void:
	if muted or not eva_enabled or not is_instance_valid(_eva_player):
		return
	var stream := _ensure_eva_stream(cue_id)
	if stream == null:
		return
	var now: int = Time.get_ticks_msec()
	var cd: int = _EVA_COOLDOWNS.get(cue_id, 2000)
	if not urgent and _last_eva_msec.has(cue_id) and (now - int(_last_eva_msec[cue_id])) < cd:
		return
	if urgent and _last_eva_msec.has(cue_id) and (now - int(_last_eva_msec[cue_id])) < 1200:
		return
	_last_eva_msec[cue_id] = now

	if _eva_player.playing:
		if urgent:
			_eva_pending = ""
			_eva_player.stop()
			_eva_player.stream = stream
			_eva_player.play()
		else:
			_eva_pending = cue_id
		return
	_eva_player.stream = stream
	_eva_player.play()

func _on_eva_finished() -> void:
	if muted or not eva_enabled or _eva_pending.is_empty():
		_eva_pending = ""
		return
	var next_id := _eva_pending
	_eva_pending = ""
	var stream := _ensure_eva_stream(next_id)
	if stream != null and is_instance_valid(_eva_player):
		_eva_player.stream = stream
		_eva_player.play()

func set_command_voice(faction: String) -> void:
	_stop_speech()
	_last_eva_msec.clear()
	_eva_streams.clear()
	_command_pitch = {"allied":1.0, "china":1.09, "soviet":0.88}[faction]
	_voice_dir = "" if faction == "allied" else faction + "/"

func _ensure_eva_stream(cue_id: String) -> AudioStream:
	if _eva_streams.has(cue_id):
		return _eva_streams[cue_id]
	var path := _EVA_DIR + _voice_dir + cue_id + ".wav"
	var stream: AudioStream = null
	if ResourceLoader.exists(path):
		stream = ResourceLoader.load(path)
	elif FileAccess.file_exists(path):
		stream = AudioStreamWAV.load_from_file(path)
	if stream != null:
		_eva_streams[cue_id] = stream
	return stream

func _acquire_player() -> AudioStreamPlayer:
	if _players.is_empty():
		return null
	for i in range(POOL_SIZE):
		var idx := (_sfx_cursor + i) % POOL_SIZE
		if not _players[idx].playing:
			_sfx_cursor = (idx + 1) % POOL_SIZE
			return _players[idx]
	var chosen := _players[_sfx_cursor]
	_sfx_cursor = (_sfx_cursor + 1) % POOL_SIZE
	return chosen

func _acquire_ui_player() -> AudioStreamPlayer:
	if _ui_players.is_empty():
		return null
	for i in range(UI_POOL_SIZE):
		var idx := (_ui_cursor + i) % UI_POOL_SIZE
		if not _ui_players[idx].playing:
			_ui_cursor = (idx + 1) % UI_POOL_SIZE
			return _ui_players[idx]
	var chosen := _ui_players[_ui_cursor]
	_ui_cursor = (_ui_cursor + 1) % UI_POOL_SIZE
	return chosen

func _ensure_stream(sfx_id: String) -> AudioStreamWAV:
	if _streams.has(sfx_id):
		return _streams[sfx_id]
	var wav: AudioStreamWAV = null
	match sfx_id:
		"click": wav = _synth_tone_seq([880.0], [0.035], 0, 0.35)
		"tab": wav = _synth_tone_seq([520.0, 740.0], [0.03, 0.04], 2, 0.4)
		"select": wav = _synth_tone_seq([680.0, 920.0], [0.03, 0.05], 3, 0.35)
		"move": wav = _synth_tone_seq([780.0, 1040.0], [0.035, 0.055], 0, 0.28)
		"attack": wav = _synth_tone_seq([960.0, 620.0, 960.0], [0.03, 0.03, 0.05], 1, 0.32)
		"ready": wav = _synth_tone_seq([523.25, 659.25, 783.99], [0.08, 0.08, 0.16], 2, 0.45)
		"repair": wav = _synth_tone_seq([587.33, 880.0, 1174.66], [0.04, 0.04, 0.07], 2, 0.36)
		"place": wav = _synth_impact(0.22, 160.0, 48.0, 0.72)
		"sell": wav = _synth_tone_seq([740.0, 587.0, 988.0], [0.06, 0.06, 0.12], 2, 0.42)
		"ore_dump": wav = _synth_tone_seq([440.0, 660.0, 880.0], [0.05, 0.05, 0.10], 3, 0.38)
		"low_power": wav = _synth_sweep(0.45, 340.0, 110.0, 1, 0.45)
		"radar_on": wav = _synth_sweep(0.32, 420.0, 1120.0, 3, 0.40)
		"alert": wav = _synth_tone_seq([880.0, 440.0, 880.0, 440.0], [0.08, 0.08, 0.08, 0.12], 0, 0.36)
		"bullet": wav = _synth_impact(0.08, 520.0, 140.0, 0.45)
		"cannon": wav = _synth_impact(0.28, 220.0, 42.0, 0.78)
		"rocket": wav = _synth_noise_sweep(0.26, 0.55)
		"prism": wav = _synth_sweep(0.34, 1520.0, 480.0, 3, 0.52)
		"tesla": wav = _synth_tesla(0.36)
		"explosion": wav = _synth_impact(0.48, 150.0, 32.0, 0.84)
		"rumble": wav = _synth_impact(0.85, 76, 24, 0.85)
		"boom": wav = _synth_impact(0.32, 115, 37, 0.64)
		"flyby": wav = _synth_noise_sweep(1.02, 0.7)
		"nuke": wav = _synth_nuke(1.15)
		"victory_stinger": wav = _synth_tone_seq([392.0, 523.25, 659.25, 783.99, 1046.5], [0.10, 0.10, 0.10, 0.14, 0.32], 2, 0.52)
		"defeat_stinger": wav = _synth_tone_seq([392.0, 349.23, 311.13, 261.63], [0.16, 0.16, 0.18, 0.38], 1, 0.44)
		_: return null
	_streams[sfx_id] = wav
	return wav

func _wrap_wav(bytes: PackedByteArray) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	wav.data = bytes
	return wav

# wave: 0=square, 1=saw, 2=triangle, 3=sine
func _synth_tone_seq(freqs: Array, durs: Array, wave: int, gain: float) -> AudioStreamWAV:
	var total_samples: int = 0
	for d in durs:
		total_samples += int(float(d) * MIX_RATE)
	var bytes := PackedByteArray()
	bytes.resize(total_samples * 2)
	var idx: int = 0
	var scale := gain * 32767.0
	for s_i in range(freqs.size()):
		var step: float = float(freqs[s_i]) * INV_MIX_RATE
		var count: int = int(float(durs[s_i]) * MIX_RATE)
		var inv_count: float = 1.0 / maxf(1.0, float(count))
		var phase: float = 0.0
		for j in range(count):
			var t: float = float(j) * inv_count
			var env: float = minf(1.0, t * 14.0) * (1.0 - t)
			var frac: float = phase - floorf(phase)
			var osc: float
			if wave == 0: osc = 1.0 if frac < 0.5 else -1.0
			elif wave == 1: osc = 2.0 * frac - 1.0
			elif wave == 2: osc = 1.0 - 4.0 * absf(frac - 0.5)
			else: osc = sin(TAU * frac)
			bytes.encode_s16(idx * 2, clampi(int(osc * env * scale), -32767, 32767))
			phase += step
			idx += 1
	return _wrap_wav(bytes)

func _synth_sweep(dur: float, f0: float, f1: float, wave: int, gain: float) -> AudioStreamWAV:
	var count: int = int(dur * MIX_RATE)
	var inv_count: float = 1.0 / float(count)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	var phase: float = 0.0
	var scale := gain * 32767.0
	var df := f1 - f0
	for i in range(count):
		var t: float = float(i) * inv_count
		var env: float = minf(1.0, t * 18.0) * pow(1.0 - t, 0.7)
		var frac: float = phase - floorf(phase)
		var osc: float = (2.0 * frac - 1.0) if wave == 1 else sin(TAU * frac)
		bytes.encode_s16(i * 2, clampi(int(osc * env * scale), -32767, 32767))
		phase += (f0 + df * t) * INV_MIX_RATE
	return _wrap_wav(bytes)

func _synth_impact(dur: float, f0: float, f1: float, gain: float) -> AudioStreamWAV:
	var count: int = int(dur * MIX_RATE)
	var inv_count: float = 1.0 / float(count)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	var phase: float = 0.0
	var lp: float = 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = int(f0 * 100.0 + dur * 1000.0)
	var scale := gain * 32767.0
	for i in range(count):
		var t: float = float(i) * inv_count
		var f: float = lerpf(f0, f1, pow(t, 0.45))
		var tone: float = sin(TAU * phase)
		lp = lerpf(lp, rng.randf_range(-1.0, 1.0), 0.25)
		var env: float = pow(1.0 - t, 1.45)
		var mixed: float = (tone * 0.44 + lp * 0.56) * env
		bytes.encode_s16(i * 2, clampi(int(mixed * scale), -32767, 32767))
		phase += f * INV_MIX_RATE
	return _wrap_wav(bytes)

func _synth_noise_sweep(dur: float, gain: float) -> AudioStreamWAV:
	var count: int = int(dur * MIX_RATE)
	var inv_count: float = 1.0 / float(count)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4207
	var lp: float = 0.0
	var scale := gain * 32767.0
	for i in range(count):
		var t: float = float(i) * inv_count
		lp = lerpf(lp, rng.randf_range(-1.0, 1.0), lerpf(0.45, 0.12, t))
		var env: float = minf(1.0, t * 10.0) * pow(1.0 - t, 0.85)
		bytes.encode_s16(i * 2, clampi(int(lp * env * scale), -32767, 32767))
	return _wrap_wav(bytes)

func _synth_tesla(dur: float) -> AudioStreamWAV:
	var count: int = int(dur * MIX_RATE)
	var inv_count: float = 1.0 / float(count)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9001
	var phase: float = 0.0
	for i in range(count):
		var t: float = float(i) * inv_count
		var f: float = 320.0 + sin(t * 95.0) * 180.0 + rng.randf_range(-180.0, 260.0)
		var frac: float = phase - floorf(phase)
		var zap: float = (2.0 * frac - 1.0) * 0.62 + rng.randf_range(-0.35, 0.35)
		var env: float = pow(1.0 - t, 0.65) * (0.6 + 0.4 * sin(t * 140.0))
		bytes.encode_s16(i * 2, clampi(int(zap * env * 18021.85), -32767, 32767))
		phase += maxf(60.0, f) * INV_MIX_RATE
	return _wrap_wav(bytes)

func _synth_nuke(dur: float) -> AudioStreamWAV:
	var count: int = int(dur * MIX_RATE)
	var inv_count: float = 1.0 / float(count)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	var lp: float = 0.0
	var phase: float = 0.0
	for i in range(count):
		var t: float = float(i) * inv_count
		var f: float = lerpf(180.0, 26.0, pow(t, 0.35))
		lp = lerpf(lp, rng.randf_range(-1.0, 1.0), 0.14)
		var sub: float = sin(TAU * phase)
		var env: float = minf(1.0, t * 20.0) * pow(1.0 - t, 0.75)
		var mixed: float = (sub * 0.42 + lp * 0.58) * env
		bytes.encode_s16(i * 2, clampi(int(mixed * 28800.0), -32767, 32767))
		phase += f * INV_MIX_RATE
	return _wrap_wav(bytes)
