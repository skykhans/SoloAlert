extends Node
## Procedural 16-bit PCM retro RTS sound synthesizer and pooled audio player.

const MIX_RATE: int = 22050
const INV_MIX_RATE: float = 1.0 / 22050.0
const POOL_SIZE: int = 16
const _MIN_GAPS := {
	"cannon": 70, "explosion": 70, "tesla": 70, "prism": 70,
	"low_power": 250, "alert": 250, "ready": 250,
}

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
	# Synthesize BGM upfront (expected immediately by audio tests) and build SFX lazily on first play.
	_streams["bgm_march"] = _synth_march_bgm()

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

	var player: AudioStreamPlayer = _acquire_player()
	if player == null:
		return
	player.stream = stream
	player.volume_db = master_volume_db + volume_offset_db
	player.pitch_scale = randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter) if pitch_jitter > 0.0 else 1.0
	player.play()

func _acquire_player() -> AudioStreamPlayer:
	for p in _players:
		if not p.playing:
			return p
	return _players[0]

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
		"place": wav = _synth_impact(0.22, 160.0, 48.0, 0.75)
		"sell": wav = _synth_tone_seq([740.0, 587.0, 988.0], [0.06, 0.06, 0.12], 2, 0.42)
		"ore_dump": wav = _synth_tone_seq([440.0, 660.0, 880.0], [0.05, 0.05, 0.10], 3, 0.38)
		"low_power": wav = _synth_sweep(0.45, 340.0, 110.0, 1, 0.45)
		"radar_on": wav = _synth_sweep(0.32, 420.0, 1120.0, 3, 0.40)
		"alert": wav = _synth_tone_seq([880.0, 440.0, 880.0, 440.0], [0.08, 0.08, 0.08, 0.12], 0, 0.36)
		"bullet": wav = _synth_impact(0.08, 520.0, 140.0, 0.45)
		"cannon": wav = _synth_impact(0.28, 220.0, 42.0, 0.85)
		"rocket": wav = _synth_noise_sweep(0.26, 0.55)
		"prism": wav = _synth_sweep(0.34, 1520.0, 480.0, 3, 0.55)
		"tesla": wav = _synth_tesla(0.36)
		"explosion": wav = _synth_impact(0.48, 150.0, 32.0, 0.92)
		"nuke": wav = _synth_nuke(1.15)
		"bgm_march": wav = _synth_march_bgm()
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
		bytes.encode_s16(i * 2, clampi(int((tone * 0.6 + lp * 0.75) * env * scale), -32767, 32767))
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
		var zap: float = (2.0 * frac - 1.0) * 0.65 + rng.randf_range(-0.4, 0.4)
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
		bytes.encode_s16(i * 2, clampi(int((sub * 0.55 + lp * 0.85) * env * 29490.3), -32767, 32767))
		phase += f * INV_MIX_RATE
	return _wrap_wav(bytes)

func _synth_march_bgm() -> AudioStreamWAV:
	# 16-beat industrial military march loop (120 BPM -> 8.0 seconds seamless)
	var steps: int = 32
	var step_samples: int = int(0.25 * MIX_RATE)
	var count: int = steps * step_samples
	var inv_step: float = 1.0 / float(step_samples)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)

	var bass_notes := PackedFloat32Array([
		82.41, 82.41, 98.00, 82.41, 110.00, 98.00, 82.41, 73.42,
		82.41, 82.41, 98.00, 82.41, 123.47, 110.00, 98.00, 92.50,
		82.41, 82.41, 98.00, 82.41, 110.00, 98.00, 82.41, 73.42,
		98.00, 98.00, 110.00, 123.47, 110.00, 98.00, 92.50, 82.41,
	])
	var lead_notes := PackedFloat32Array([
		0.0, 0.0, 0.0, 0.0, 329.63, 0.0, 392.00, 329.63,
		440.00, 0.0, 392.00, 329.63, 293.66, 0.0, 0.0, 0.0,
		0.0, 0.0, 0.0, 0.0, 329.63, 0.0, 392.00, 440.00,
		493.88, 0.0, 440.00, 392.00, 329.63, 0.0, 293.66, 0.0,
	])
	var rng := RandomNumberGenerator.new()
	rng.seed = 1995
	var bass_ph: float = 0.0
	var lead_ph: float = 0.0
	var kick_ph: float = 0.0
	var sample_idx: int = 0

	for s_idx in range(steps):
		var bass_step: float = bass_notes[s_idx] * INV_MIX_RATE
		var lf: float = lead_notes[s_idx]
		var has_lead: bool = lf > 1.0
		var lead_step: float = lf * INV_MIX_RATE
		if not has_lead:
			lead_ph = 0.0
		var is_kick: bool = (s_idx & 1) == 0
		if not is_kick:
			kick_ph = 0.0
		var is_snare: bool = (s_idx & 3) == 2
		var is_hat: bool = (s_idx & 1) == 1

		for j in range(step_samples):
			var local_t: float = float(j) * inv_step
			var rem_t: float = 1.0 - local_t
			var b_frac: float = bass_ph - floorf(bass_ph)
			var val: float = ((2.0 * b_frac - 1.0) * 0.5 + sin(TAU * b_frac) * 0.5) * pow(rem_t, 0.55) * 0.24
			bass_ph += bass_step

			if has_lead:
				var l_frac: float = lead_ph - floorf(lead_ph)
				val += (1.0 if l_frac < 0.5 else -1.0) * minf(1.0, local_t * 14.0) * pow(rem_t, 0.45) * 0.13
				lead_ph += lead_step

			if is_kick:
				var kf: float = lerpf(130.0, 42.0, minf(1.0, local_t * 2.5))
				val += sin(TAU * kick_ph) * pow(rem_t, 1.8) * 0.30
				kick_ph += kf * INV_MIX_RATE
			if is_snare:
				val += rng.randf_range(-1.0, 1.0) * pow(rem_t, 2.2) * 0.18
			elif is_hat:
				val += rng.randf_range(-1.0, 1.0) * (rem_t * rem_t * rem_t * rem_t) * 0.08

			bytes.encode_s16(sample_idx * 2, clampi(int(clampf(val, -0.9, 0.9) * 32767.0), -32767, 32767))
			sample_idx += 1

	var wav := _wrap_wav(bytes)
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = count
	return wav
