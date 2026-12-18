extends Node
## Procedural 16-bit PCM retro RTS sound synthesizer, bus-managed mixer, spatial SFX, multi-track BGM, and Chinese EVA voice announcer.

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
var _eva_streams: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _ui_players: Array[AudioStreamPlayer] = []
var _bgm_player: AudioStreamPlayer
var _eva_player: AudioStreamPlayer
var _sfx_cursor: int = 0
var _ui_cursor: int = 0
var _eva_pending: String = ""
var _last_played_msec: Dictionary = {}
var _last_eva_msec: Dictionary = {}

var muted: bool = false
var bgm_enabled: bool = true
var eva_enabled: bool = true
var master_volume_db: float = -6.0
var sfx_volume_db: float = 0.0
var bgm_volume_db: float = -7.0
var eva_volume_db: float = 1.0
var _active_bgm_id: String = "bgm_march"

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_buses()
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
	_bgm_player = AudioStreamPlayer.new()
	_bgm_player.bus = "BGM"
	add_child(_bgm_player)
	_eva_player = AudioStreamPlayer.new()
	_eva_player.bus = "EVA"
	_eva_player.finished.connect(_on_eva_finished)
	add_child(_eva_player)
	_apply_bus_volumes()
	# Synthesize core march BGM upfront (expected immediately by audio tests) and build other tracks/SFX lazily.
	_streams["bgm_march"] = _synth_march_bgm()

func _setup_buses() -> void:
	var master_idx := AudioServer.get_bus_index("Master")
	if master_idx >= 0:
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
	for bus_name in ["SFX", "UI", "BGM", "EVA"]:
		if AudioServer.get_bus_index(bus_name) < 0:
			var idx := AudioServer.bus_count
			AudioServer.add_bus(idx)
			AudioServer.set_bus_name(idx, bus_name)
			AudioServer.set_bus_send(idx, "Master")

func _apply_bus_volumes() -> void:
	var master_idx := AudioServer.get_bus_index("Master")
	if master_idx >= 0:
		AudioServer.set_bus_volume_db(master_idx, master_volume_db)
		AudioServer.set_bus_mute(master_idx, muted)
	var sfx_idx := AudioServer.get_bus_index("SFX")
	if sfx_idx >= 0: AudioServer.set_bus_volume_db(sfx_idx, sfx_volume_db)
	var ui_idx := AudioServer.get_bus_index("UI")
	if ui_idx >= 0: AudioServer.set_bus_volume_db(ui_idx, sfx_volume_db)
	var bgm_idx := AudioServer.get_bus_index("BGM")
	if bgm_idx >= 0: AudioServer.set_bus_volume_db(bgm_idx, bgm_volume_db)
	var eva_idx := AudioServer.get_bus_index("EVA")
	if eva_idx >= 0: AudioServer.set_bus_volume_db(eva_idx, eva_volume_db)

func _exit_tree() -> void:
	if is_instance_valid(_bgm_player):
		_bgm_player.stop()
		_bgm_player.stream = null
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
	_apply_bus_volumes()
	if muted:
		_eva_pending = ""
		if is_instance_valid(_bgm_player):
			_bgm_player.stop()
		if is_instance_valid(_eva_player):
			_eva_player.stop()
		for p in _players:
			p.stop()
		for up in _ui_players:
			up.stop()
	elif bgm_enabled and is_instance_valid(_bgm_player) and _bgm_player.stream != null and not _bgm_player.playing:
		_bgm_player.play()

func set_bgm_enabled(value: bool) -> void:
	bgm_enabled = value
	if not is_instance_valid(_bgm_player):
		return
	if not bgm_enabled or muted:
		_bgm_player.stop()
	else:
		var track := _ensure_stream(_active_bgm_id)
		if track != null:
			_bgm_player.stream = track
			_bgm_player.play()

func set_eva_enabled(value: bool) -> void:
	eva_enabled = value
	if not eva_enabled:
		_eva_pending = ""
		if is_instance_valid(_eva_player):
			_eva_player.stop()

func start_battle_bgm(faction: String = "") -> void:
	if faction == "allied":
		_active_bgm_id = "bgm_allied"
	elif faction == "soviet":
		_active_bgm_id = "bgm_soviet"
	else:
		_active_bgm_id = "bgm_march"
	if muted or not bgm_enabled or not is_instance_valid(_bgm_player):
		return
	var track := _ensure_stream(_active_bgm_id)
	if track != null:
		if _bgm_player.stream != track:
			_bgm_player.stream = track
			_bgm_player.play()
		elif not _bgm_player.playing:
			_bgm_player.play()

func stop_bgm() -> void:
	_eva_pending = ""
	if is_instance_valid(_bgm_player):
		_bgm_player.stop()
		_bgm_player.stream = null
	if is_instance_valid(_eva_player):
		_eva_player.stop()

func set_volume_linear(linear: float) -> void:
	var c: float = clampf(linear, 0.0, 1.0)
	if c <= 0.01:
		master_volume_db = -60.0
		set_muted(true)
	else:
		master_volume_db = linear_to_db(c) - 4.0
		set_muted(false)
		_apply_bus_volumes()

func set_channel_volumes(sfx_linear: float, bgm_linear: float, eva_linear: float = 1.0) -> void:
	sfx_volume_db = linear_to_db(maxf(0.001, clampf(sfx_linear, 0.0, 1.0)))
	bgm_volume_db = linear_to_db(maxf(0.001, clampf(bgm_linear, 0.0, 1.0))) - 7.0
	eva_volume_db = linear_to_db(maxf(0.001, clampf(eva_linear, 0.0, 1.0))) + 1.0
	_apply_bus_volumes()

func play(sfx_id: String, volume_offset_db: float = 0.0, pitch_jitter: float = 0.05) -> void:
	if muted:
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
	var player: AudioStreamPlayer = _acquire_ui_player() if is_ui else _acquire_player()
	if player == null:
		return
	player.stream = stream
	player.volume_db = volume_offset_db
	player.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter) if pitch_jitter > 0.0 else 1.0
	player.play()

func play_at(world: Node, sfx_id: String, world_pos: Vector2, volume_offset_db: float = 0.0, pitch_jitter: float = 0.05, ignore_fog: bool = false) -> void:
	if muted:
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
	play(sfx_id, volume_offset_db + atten_db, pitch_jitter)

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

func _ensure_eva_stream(cue_id: String) -> AudioStream:
	if _eva_streams.has(cue_id):
		return _eva_streams[cue_id]
	var path := _EVA_DIR + cue_id + ".wav"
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
		"nuke": wav = _synth_nuke(1.15)
		"victory_stinger": wav = _synth_tone_seq([392.0, 523.25, 659.25, 783.99, 1046.5], [0.10, 0.10, 0.10, 0.14, 0.32], 2, 0.52)
		"defeat_stinger": wav = _synth_tone_seq([392.0, 349.23, 311.13, 261.63], [0.16, 0.16, 0.18, 0.38], 1, 0.44)
		"bgm_march": wav = _synth_march_bgm()
		"bgm_allied": wav = _synth_allied_bgm()
		"bgm_soviet": wav = _synth_soviet_bgm()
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

func _synth_sequenced_bgm(bass_notes: PackedFloat32Array, lead_notes: PackedFloat32Array, pad_notes: PackedFloat32Array, step_sec: float, seed_val: int, lead_wave: int) -> AudioStreamWAV:
	var steps: int = bass_notes.size()
	var step_samples: int = int(step_sec * MIX_RATE)
	var count: int = steps * step_samples
	var inv_step: float = 1.0 / float(step_samples)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var bass_ph: float = 0.0
	var lead_ph: float = 0.0
	var pad_ph: float = 0.0
	var kick_ph: float = 0.0
	var sample_idx: int = 0

	for s_idx in range(steps):
		var bass_step: float = bass_notes[s_idx] * INV_MIX_RATE
		var lf: float = lead_notes[s_idx]
		var has_lead: bool = lf > 1.0
		var lead_step: float = lf * INV_MIX_RATE
		if not has_lead:
			lead_ph = 0.0
		var pf: float = pad_notes[s_idx] if s_idx < pad_notes.size() else 0.0
		var has_pad: bool = pf > 1.0
		var pad_step: float = pf * INV_MIX_RATE
		var is_kick: bool = (s_idx & 1) == 0
		if not is_kick:
			kick_ph = 0.0
		var is_snare: bool = (s_idx & 3) == 2 or (s_idx == steps - 1)
		var is_hat: bool = (s_idx & 1) == 1

		for j in range(step_samples):
			var local_t: float = float(j) * inv_step
			var rem_t: float = 1.0 - local_t
			var b_frac: float = bass_ph - floorf(bass_ph)
			var val: float = ((2.0 * b_frac - 1.0) * 0.45 + sin(TAU * b_frac) * 0.55) * pow(rem_t, 0.55) * 0.24
			bass_ph += bass_step

			if has_lead:
				var l_frac: float = lead_ph - floorf(lead_ph)
				var l_osc: float = (1.0 if l_frac < 0.5 else -1.0) if lead_wave == 0 else (2.0 * l_frac - 1.0)
				val += l_osc * minf(1.0, local_t * 14.0) * pow(rem_t, 0.45) * 0.12
				lead_ph += lead_step

			if has_pad:
				var p_frac: float = pad_ph - floorf(pad_ph)
				val += (sin(TAU * p_frac) * 0.65 + (1.0 - 4.0 * absf(p_frac - 0.5)) * 0.35) * 0.09
				pad_ph += pad_step

			if is_kick:
				var kf: float = lerpf(130.0, 42.0, minf(1.0, local_t * 2.5))
				val += sin(TAU * kick_ph) * pow(rem_t, 1.8) * 0.28
				kick_ph += kf * INV_MIX_RATE
			if is_snare:
				val += rng.randf_range(-1.0, 1.0) * pow(rem_t, 2.2) * 0.16
			elif is_hat:
				val += rng.randf_range(-1.0, 1.0) * (rem_t * rem_t * rem_t * rem_t) * 0.07

			bytes.encode_s16(sample_idx * 2, clampi(int(clampf(val, -0.88, 0.88) * 32767.0), -32767, 32767))
			sample_idx += 1

	var wav := _wrap_wav(bytes)
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = count
	return wav

func _synth_march_bgm() -> AudioStreamWAV:
	# 64-step (16s @ 120 BPM) tactical industrial march loop
	var bass := PackedFloat32Array([
		82.41, 82.41, 98.00, 82.41, 110.00, 98.00, 82.41, 73.42,
		82.41, 82.41, 98.00, 82.41, 123.47, 110.00, 98.00, 92.50,
		82.41, 82.41, 98.00, 82.41, 110.00, 98.00, 82.41, 73.42,
		98.00, 98.00, 110.00, 123.47, 110.00, 98.00, 92.50, 82.41,
		73.42, 73.42, 82.41, 98.00, 110.00, 110.00, 98.00, 82.41,
		65.41, 65.41, 73.42, 82.41, 98.00, 92.50, 82.41, 73.42,
		82.41, 82.41, 110.00, 98.00, 123.47, 110.00, 98.00, 82.41,
		98.00, 110.00, 123.47, 130.81, 123.47, 110.00, 98.00, 82.41,
	])
	var lead := PackedFloat32Array([
		0.0, 0.0, 0.0, 0.0, 329.63, 0.0, 392.00, 329.63,
		440.00, 0.0, 392.00, 329.63, 293.66, 0.0, 0.0, 0.0,
		0.0, 0.0, 0.0, 0.0, 329.63, 0.0, 392.00, 440.00,
		493.88, 0.0, 440.00, 392.00, 329.63, 0.0, 293.66, 0.0,
		293.66, 0.0, 329.63, 392.00, 440.00, 0.0, 392.00, 0.0,
		261.63, 0.0, 293.66, 329.63, 392.00, 369.99, 329.63, 0.0,
		329.63, 392.00, 440.00, 0.0, 493.88, 440.00, 392.00, 329.63,
		392.00, 440.00, 493.88, 523.25, 493.88, 440.00, 392.00, 0.0,
	])
	var pad := PackedFloat32Array([
		164.81, 164.81, 164.81, 164.81, 164.81, 164.81, 164.81, 164.81,
		196.00, 196.00, 196.00, 196.00, 185.00, 185.00, 185.00, 185.00,
		164.81, 164.81, 164.81, 164.81, 164.81, 164.81, 164.81, 164.81,
		196.00, 196.00, 220.00, 220.00, 185.00, 185.00, 164.81, 164.81,
		146.83, 146.83, 146.83, 146.83, 220.00, 220.00, 196.00, 196.00,
		130.81, 130.81, 146.83, 146.83, 196.00, 185.00, 164.81, 146.83,
		164.81, 164.81, 220.00, 220.00, 246.94, 246.94, 196.00, 196.00,
		196.00, 220.00, 246.94, 261.63, 246.94, 220.00, 196.00, 164.81,
	])
	return _synth_sequenced_bgm(bass, lead, pad, 0.25, 1995, 0)

func _synth_allied_bgm() -> AudioStreamWAV:
	# 64-step (~15.2s @ 126 BPM) brisk Allied synth-rock tactical theme
	var bass := PackedFloat32Array([
		110.00, 110.00, 130.81, 110.00, 146.83, 130.81, 110.00, 98.00,
		110.00, 110.00, 130.81, 146.83, 164.81, 146.83, 130.81, 110.00,
		87.31, 87.31, 110.00, 130.81, 146.83, 130.81, 110.00, 87.31,
		98.00, 98.00, 123.47, 146.83, 164.81, 146.83, 123.47, 98.00,
		110.00, 110.00, 146.83, 130.81, 164.81, 146.83, 130.81, 110.00,
		130.81, 130.81, 146.83, 164.81, 196.00, 164.81, 146.83, 130.81,
		87.31, 98.00, 110.00, 130.81, 146.83, 164.81, 146.83, 130.81,
		98.00, 110.00, 123.47, 146.83, 164.81, 146.83, 130.81, 110.00,
	])
	var lead := PackedFloat32Array([
		440.00, 0.0, 523.25, 440.00, 587.33, 0.0, 523.25, 440.00,
		659.25, 0.0, 587.33, 523.25, 440.00, 0.0, 392.00, 0.0,
		349.23, 0.0, 440.00, 523.25, 587.33, 0.0, 523.25, 440.00,
		392.00, 493.88, 587.33, 0.0, 659.25, 587.33, 493.88, 0.0,
		440.00, 523.25, 587.33, 0.0, 659.25, 0.0, 587.33, 523.25,
		523.25, 587.33, 659.25, 0.0, 783.99, 659.25, 587.33, 0.0,
		698.46, 659.25, 587.33, 523.25, 587.33, 0.0, 523.25, 440.00,
		493.88, 587.33, 659.25, 0.0, 587.33, 523.25, 440.00, 0.0,
	])
	var pad := PackedFloat32Array([
		220.00, 220.00, 220.00, 220.00, 220.00, 220.00, 220.00, 220.00,
		261.63, 261.63, 261.63, 261.63, 220.00, 220.00, 196.00, 196.00,
		174.61, 174.61, 174.61, 174.61, 174.61, 174.61, 174.61, 174.61,
		196.00, 196.00, 196.00, 196.00, 246.94, 246.94, 196.00, 196.00,
		220.00, 220.00, 220.00, 220.00, 261.63, 261.63, 261.63, 261.63,
		261.63, 261.63, 293.66, 293.66, 329.63, 329.63, 293.66, 261.63,
		174.61, 174.61, 220.00, 220.00, 293.66, 293.66, 261.63, 261.63,
		196.00, 196.00, 246.94, 246.94, 220.00, 220.00, 220.00, 220.00,
	])
	return _synth_sequenced_bgm(bass, lead, pad, 0.238, 2001, 0)

func _synth_soviet_bgm() -> AudioStreamWAV:
	# 64-step (~16.8s @ 114 BPM) heavy Soviet minor iron-march theme
	var bass := PackedFloat32Array([
		73.42, 73.42, 73.42, 87.31, 82.41, 73.42, 65.41, 73.42,
		73.42, 73.42, 98.00, 87.31, 82.41, 73.42, 69.30, 73.42,
		65.41, 65.41, 73.42, 82.41, 87.31, 82.41, 73.42, 65.41,
		55.00, 55.00, 65.41, 73.42, 82.41, 73.42, 69.30, 55.00,
		73.42, 73.42, 87.31, 98.00, 110.00, 98.00, 87.31, 82.41,
		73.42, 73.42, 82.41, 87.31, 98.00, 87.31, 82.41, 73.42,
		65.41, 73.42, 82.41, 87.31, 98.00, 110.00, 98.00, 87.31,
		82.41, 82.41, 73.42, 69.30, 73.42, 82.41, 87.31, 73.42,
	])
	var lead := PackedFloat32Array([
		0.0, 0.0, 293.66, 0.0, 349.23, 329.63, 293.66, 0.0,
		293.66, 0.0, 392.00, 349.23, 329.63, 0.0, 277.18, 0.0,
		261.63, 0.0, 293.66, 329.63, 349.23, 329.63, 293.66, 0.0,
		220.00, 0.0, 261.63, 293.66, 329.63, 0.0, 277.18, 0.0,
		293.66, 349.23, 440.00, 0.0, 392.00, 349.23, 329.63, 0.0,
		293.66, 329.63, 349.23, 0.0, 392.00, 349.23, 329.63, 293.66,
		261.63, 293.66, 329.63, 349.23, 392.00, 440.00, 392.00, 349.23,
		329.63, 0.0, 293.66, 277.18, 293.66, 0.0, 0.0, 0.0,
	])
	var pad := PackedFloat32Array([
		146.83, 146.83, 146.83, 146.83, 146.83, 146.83, 146.83, 146.83,
		174.61, 174.61, 174.61, 174.61, 164.81, 164.81, 138.59, 138.59,
		130.81, 130.81, 130.81, 130.81, 174.61, 174.61, 146.83, 146.83,
		110.00, 110.00, 130.81, 130.81, 164.81, 164.81, 138.59, 138.59,
		146.83, 146.83, 174.61, 174.61, 220.00, 220.00, 196.00, 196.00,
		146.83, 146.83, 164.81, 164.81, 196.00, 196.00, 164.81, 146.83,
		130.81, 130.81, 164.81, 164.81, 196.00, 196.00, 220.00, 174.61,
		164.81, 164.81, 146.83, 138.59, 146.83, 146.83, 146.83, 146.83,
	])
	return _synth_sequenced_bgm(bass, lead, pad, 0.263, 1996, 1)
