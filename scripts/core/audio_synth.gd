extends Node
## Procedural 16-bit PCM retro RTS sound synthesizer and pooled audio player.

const MIX_RATE: int = 22050
const POOL_SIZE: int = 16

var _streams: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _bgm_player: AudioStreamPlayer
var _last_played_msec: Dictionary = {}
var muted: bool = false
var bgm_enabled: bool = true
var master_volume_db: float = -6.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for i in range(POOL_SIZE):
		var p := AudioStreamPlayer.new()
		p.volume_db = master_volume_db
		add_child(p)
		_players.append(p)
	_bgm_player = AudioStreamPlayer.new()
	_bgm_player.volume_db = master_volume_db - 7.0
	add_child(_bgm_player)
	_build_all_streams()

func _exit_tree() -> void:
	if is_instance_valid(_bgm_player):
		_bgm_player.stop()
		_bgm_player.stream = null
	for p in _players:
		if is_instance_valid(p):
			p.stop()
			p.stream = null
	_players.clear()
	_streams.clear()

func set_muted(value: bool) -> void:
	muted = value
	if muted:
		if is_instance_valid(_bgm_player):
			_bgm_player.stop()
		for p in _players:
			p.stop()
	elif bgm_enabled and is_instance_valid(_bgm_player) and _bgm_player.stream != null and not _bgm_player.playing:
		_bgm_player.play()

func set_bgm_enabled(value: bool) -> void:
	bgm_enabled = value
	if not is_instance_valid(_bgm_player):
		return
	if not bgm_enabled or muted:
		_bgm_player.stop()
	elif _streams.has("bgm_march"):
		_bgm_player.stream = _streams["bgm_march"]
		_bgm_player.play()

func start_battle_bgm() -> void:
	if muted or not bgm_enabled or not is_instance_valid(_bgm_player):
		return
	if _streams.has("bgm_march"):
		_bgm_player.stream = _streams["bgm_march"]
		_bgm_player.volume_db = master_volume_db - 7.0
		if not _bgm_player.playing:
			_bgm_player.play()

func stop_bgm() -> void:
	if is_instance_valid(_bgm_player):
		_bgm_player.stop()

func set_volume_linear(linear: float) -> void:
	var c: float = clampf(linear, 0.0, 1.0)
	if c <= 0.01:
		set_muted(true)
	else:
		set_muted(false)
		master_volume_db = linear_to_db(c) - 4.0
		for p in _players:
			p.volume_db = master_volume_db
		if is_instance_valid(_bgm_player):
			_bgm_player.volume_db = master_volume_db - 7.0

func play(sfx_id: String, volume_offset_db: float = 0.0, pitch_jitter: float = 0.05) -> void:
	if muted or not _streams.has(sfx_id):
		return
	var now: int = Time.get_ticks_msec()
	var min_gap: int = 45
	if sfx_id in ["cannon", "explosion", "tesla", "prism"]:
		min_gap = 70
	elif sfx_id in ["low_power", "alert", "ready"]:
		min_gap = 250
	if _last_played_msec.has(sfx_id) and (now - int(_last_played_msec[sfx_id])) < min_gap:
		return
	_last_played_msec[sfx_id] = now

	var player: AudioStreamPlayer = _acquire_player()
	if player == null:
		return
	player.stream = _streams[sfx_id]
	player.volume_db = master_volume_db + volume_offset_db
	if pitch_jitter > 0.0:
		player.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	else:
		player.pitch_scale = 1.0
	player.play()

func _acquire_player() -> AudioStreamPlayer:
	for p in _players:
		if not p.playing:
			return p
	return _players[0]

func _build_all_streams() -> void:
	_streams["click"] = _synth_tone_seq([880.0], [0.035], "square", 0.35)
	_streams["tab"] = _synth_tone_seq([520.0, 740.0], [0.03, 0.04], "triangle", 0.4)
	_streams["select"] = _synth_tone_seq([680.0, 920.0], [0.03, 0.05], "sine", 0.35)
	_streams["move"] = _synth_tone_seq([780.0, 1040.0], [0.035, 0.055], "square", 0.28)
	_streams["attack"] = _synth_tone_seq([960.0, 620.0, 960.0], [0.03, 0.03, 0.05], "saw", 0.32)
	_streams["ready"] = _synth_tone_seq([523.25, 659.25, 783.99], [0.08, 0.08, 0.16], "triangle", 0.45)
	_streams["place"] = _synth_impact(0.22, 160.0, 48.0, 0.75)
	_streams["sell"] = _synth_tone_seq([740.0, 587.0, 988.0], [0.06, 0.06, 0.12], "triangle", 0.42)
	_streams["ore_dump"] = _synth_tone_seq([440.0, 660.0, 880.0], [0.05, 0.05, 0.10], "sine", 0.38)
	_streams["low_power"] = _synth_sweep(0.45, 340.0, 110.0, "saw", 0.45)
	_streams["radar_on"] = _synth_sweep(0.32, 420.0, 1120.0, "sine", 0.40)
	_streams["alert"] = _synth_tone_seq([880.0, 440.0, 880.0, 440.0], [0.08, 0.08, 0.08, 0.12], "square", 0.36)
	_streams["bullet"] = _synth_impact(0.08, 520.0, 140.0, 0.45)
	_streams["cannon"] = _synth_impact(0.28, 220.0, 42.0, 0.85)
	_streams["rocket"] = _synth_noise_sweep(0.26, 0.55)
	_streams["prism"] = _synth_sweep(0.34, 1520.0, 480.0, "sine", 0.55)
	_streams["tesla"] = _synth_tesla(0.36)
	_streams["explosion"] = _synth_impact(0.48, 150.0, 32.0, 0.92)
	_streams["nuke"] = _synth_nuke(1.15)
	_streams["bgm_march"] = _synth_march_bgm()

func _make_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in range(samples.size()):
		var v: int = clampi(int(round(samples[i] * 32767.0)), -32767, 32767)
		bytes.encode_s16(i * 2, v)
	wav.data = bytes
	return wav

func _osc(phase: float, wave: String) -> float:
	var frac: float = phase - floor(phase)
	match wave:
		"square":
			return 1.0 if frac < 0.5 else -1.0
		"saw":
			return 2.0 * frac - 1.0
		"triangle":
			return 1.0 - 4.0 * absf(frac - 0.5)
		_:
			return sin(TAU * frac)

func _synth_tone_seq(freqs: Array, durs: Array, wave: String, gain: float) -> AudioStreamWAV:
	var total_samples: int = 0
	for d in durs:
		total_samples += int(float(d) * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(total_samples)
	var idx: int = 0
	for s_i in range(freqs.size()):
		var f: float = float(freqs[s_i])
		var count: int = int(float(durs[s_i]) * MIX_RATE)
		var phase: float = 0.0
		for j in range(count):
			var t: float = float(j) / maxf(1.0, float(count))
			var env: float = minf(1.0, t * 14.0) * (1.0 - t)
			out[idx] = _osc(phase, wave) * env * gain
			phase += f / float(MIX_RATE)
			idx += 1
	return _make_wav(out)

func _synth_sweep(dur: float, f0: float, f1: float, wave: String, gain: float) -> AudioStreamWAV:
	var count: int = int(dur * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(count)
	var phase: float = 0.0
	for i in range(count):
		var t: float = float(i) / float(count)
		var f: float = lerpf(f0, f1, t)
		var env: float = minf(1.0, t * 18.0) * pow(1.0 - t, 0.7)
		out[i] = _osc(phase, wave) * env * gain
		phase += f / float(MIX_RATE)
	return _make_wav(out)

func _synth_impact(dur: float, f0: float, f1: float, gain: float) -> AudioStreamWAV:
	var count: int = int(dur * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(count)
	var phase: float = 0.0
	var lp: float = 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = int(f0 * 100.0 + dur * 1000.0)
	for i in range(count):
		var t: float = float(i) / float(count)
		var f: float = lerpf(f0, f1, pow(t, 0.45))
		var tone: float = sin(TAU * phase)
		var noise: float = rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, noise, 0.25)
		var env: float = pow(1.0 - t, 1.45)
		out[i] = clampf((tone * 0.6 + lp * 0.75) * env * gain, -1.0, 1.0)
		phase += f / float(MIX_RATE)
	return _make_wav(out)

func _synth_noise_sweep(dur: float, gain: float) -> AudioStreamWAV:
	var count: int = int(dur * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4207
	var lp: float = 0.0
	for i in range(count):
		var t: float = float(i) / float(count)
		var n: float = rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, n, lerpf(0.45, 0.12, t))
		var env: float = minf(1.0, t * 10.0) * pow(1.0 - t, 0.85)
		out[i] = lp * env * gain
	return _make_wav(out)

func _synth_tesla(dur: float) -> AudioStreamWAV:
	var count: int = int(dur * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9001
	var phase: float = 0.0
	for i in range(count):
		var t: float = float(i) / float(count)
		var jitter: float = rng.randf_range(-180.0, 260.0)
		var f: float = 320.0 + sin(t * 95.0) * 180.0 + jitter
		var zap: float = _osc(phase, "saw") * 0.65 + rng.randf_range(-0.4, 0.4)
		var env: float = pow(1.0 - t, 0.65) * (0.6 + 0.4 * sin(t * 140.0))
		out[i] = clampf(zap * env * 0.55, -1.0, 1.0)
		phase += maxf(60.0, f) / float(MIX_RATE)
	return _make_wav(out)

func _synth_nuke(dur: float) -> AudioStreamWAV:
	var count: int = int(dur * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	var lp: float = 0.0
	var phase: float = 0.0
	for i in range(count):
		var t: float = float(i) / float(count)
		var f: float = lerpf(180.0, 26.0, pow(t, 0.35))
		var n: float = rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, n, 0.14)
		var sub: float = sin(TAU * phase)
		var env: float = minf(1.0, t * 20.0) * pow(1.0 - t, 0.75)
		out[i] = clampf((sub * 0.55 + lp * 0.85) * env * 0.9, -1.0, 1.0)
		phase += f / float(MIX_RATE)
	return _make_wav(out)

func _synth_march_bgm() -> AudioStreamWAV:
	# 16-beat industrial military march loop (120 BPM -> 8.0 seconds seamless)
	var step_dur: float = 0.25
	var steps: int = 32
	var total_dur: float = step_dur * float(steps)
	var count: int = int(total_dur * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(count)

	var bass_notes := [
		82.41, 82.41, 98.00, 82.41, 110.00, 98.00, 82.41, 73.42,
		82.41, 82.41, 98.00, 82.41, 123.47, 110.00, 98.00, 92.50,
		82.41, 82.41, 98.00, 82.41, 110.00, 98.00, 82.41, 73.42,
		98.00, 98.00, 110.00, 123.47, 110.00, 98.00, 92.50, 82.41,
	]
	var lead_notes := [
		0.0, 0.0, 0.0, 0.0, 329.63, 0.0, 392.00, 329.63,
		440.00, 0.0, 392.00, 329.63, 293.66, 0.0, 0.0, 0.0,
		0.0, 0.0, 0.0, 0.0, 329.63, 0.0, 392.00, 440.00,
		493.88, 0.0, 440.00, 392.00, 329.63, 0.0, 293.66, 0.0,
	]
	var rng := RandomNumberGenerator.new()
	rng.seed = 1995
	var bass_ph: float = 0.0
	var lead_ph: float = 0.0
	var kick_ph: float = 0.0
	var step_samples: int = int(step_dur * MIX_RATE)

	for i in range(count):
		var s_idx: int = mini(steps - 1, i / step_samples)
		var local_t: float = float(i % step_samples) / float(step_samples)
		var bf: float = float(bass_notes[s_idx])
		var bass_env: float = pow(1.0 - local_t, 0.55)
		var bass_val: float = (_osc(bass_ph, "saw") * 0.5 + sin(TAU * bass_ph) * 0.5) * bass_env * 0.24
		bass_ph += bf / float(MIX_RATE)

		var lf: float = float(lead_notes[s_idx])
		var lead_val: float = 0.0
		if lf > 1.0:
			var l_env: float = minf(1.0, local_t * 14.0) * pow(1.0 - local_t, 0.45)
			lead_val = _osc(lead_ph, "square") * l_env * 0.13
			lead_ph += lf / float(MIX_RATE)
		else:
			lead_ph = 0.0

		var drum_val: float = 0.0
		if (s_idx % 2) == 0:
			# Punchy industrial kick
			var kf: float = lerpf(130.0, 42.0, minf(1.0, local_t * 2.5))
			drum_val += sin(TAU * kick_ph) * pow(1.0 - local_t, 1.8) * 0.30
			kick_ph += kf / float(MIX_RATE)
		else:
			kick_ph = 0.0
		if (s_idx % 4) == 2:
			# Crisp march snare
			drum_val += rng.randf_range(-1.0, 1.0) * pow(1.0 - local_t, 2.2) * 0.18
		elif (s_idx % 2) == 1:
			# Closed hi-hat tick
			drum_val += rng.randf_range(-1.0, 1.0) * pow(1.0 - local_t, 4.0) * 0.08

		out[i] = clampf(bass_val + lead_val + drum_val, -0.9, 0.9)

	var wav := _make_wav(out)
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = count
	return wav
