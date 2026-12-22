extends Node
## Two alternating SFX voices keep terrain transitions out of the combat sound pool.

const RATE := 11025
const SAMPLES := RATE * 6
const FADE_SAMPLES := int(RATE * 0.25)
const CLIMATES := {
	"polar_sound":"snow", "frostfall":"snow", "oasis":"sand", "caldera":"lava",
	"mangrove":"marsh", "metro":"city", "sky_pass":"ridge", "iron_fortress":"ridge",
}

var current := ""
var _clips := {}
var _voices: Array[AudioStreamPlayer] = []
var _fade: Tween
var _warm_thread: Thread
var _warm_mutex := Mutex.new()

func _ready() -> void:
	for i in 2:
		var player := AudioStreamPlayer.new()
		player.bus = "SFX"
		add_child(player)
		_voices.append(player)
	_warm_thread = Thread.new()
	_warm_thread.start(_prewarm_clips)

func _exit_tree() -> void:
	if _warm_thread != null and _warm_thread.is_started():
		_warm_thread.wait_to_finish()
		_warm_thread = null

func _prewarm_clips() -> void:
	for kind in ["field", "water", "marsh", "sand", "snow", "lava", "ridge", "city", "allied", "china", "soviet"]:
		_warm_mutex.lock()
		var exists := _clips.has(kind)
		_warm_mutex.unlock()
		if exists: continue
		var clip := _synthesize(kind)
		_warm_mutex.lock()
		if not _clips.has(kind):
			_clips[kind] = clip
		_warm_mutex.unlock()

func stop() -> void:
	if _fade: _fade.kill()
	for voice in _voices: voice.stop()
	current = ""

func sample(map: BattleMap, point: Vector2, industrial := "") -> void:
	var kind: String = CLIMATES.get(map.map_id, "field")
	match map.get_tile(map.world_to_cell(point)):
		GameData.TileType.WATER, GameData.TileType.POOL: kind = "water"
		GameData.TileType.MARSH: kind = "marsh"
		GameData.TileType.DUNE: kind = "sand"
		GameData.TileType.ICE, GameData.TileType.SNOW: kind = "snow"
		GameData.TileType.LAVA: kind = "lava"
		GameData.TileType.HIGHLAND: kind = "ridge"
	if industrial != "": kind = industrial
	if kind == current: return
	current = kind
	_warm_mutex.lock()
	var clip: AudioStreamWAV = _clips.get(kind)
	_warm_mutex.unlock()
	if clip == null:
		clip = _synthesize(kind)
		_warm_mutex.lock()
		_clips[kind] = clip
		_warm_mutex.unlock()
	if _fade: _fade.kill()
	_voices.reverse()
	var next := _voices[0]
	var old := _voices[1]
	next.stream = clip
	next.volume_linear = 0.0
	next.play()
	_fade = create_tween().set_parallel().set_ignore_time_scale(true)
	_fade.tween_property(next, "volume_linear", 0.42, 0.5)
	_fade.tween_property(old, "volume_linear", 0.0, 0.5)
	_fade.chain().tween_callback(old.stop)

func _synthesize(kind: String) -> AudioStreamWAV:
	# Filtered wind, with surf, insects, gusts, industrial hum or volcanic rumble.
	var rng := RandomNumberGenerator.new()
	rng.seed = kind.hash()
	var total := SAMPLES + FADE_SAMPLES
	var raw := PackedFloat32Array()
	raw.resize(total)
	var low := 0.0
	var mid := 0.0
	for i in total:
		var t := float(i) / RATE
		var noise := rng.randf_range(-1.0, 1.0)
		low += 0.028 * (noise - low)
		mid += 0.19 * (noise - mid)
		var gust := 0.5 + 0.5 * sin(TAU * t / 3.0 + sin(TAU * t / 6.0))
		var wave := low * (0.45 + 0.35 * gust)
		match kind:
			"water": wave += (mid + noise * 0.08) * (0.08 + 0.45 * gust * gust)
			"marsh", "field":
				var pitch := 2850 if kind == "marsh" else 1740
				var chirp := maxf(0, sin(TAU * t * 4)) * maxf(0, sin(TAU * t * 0.5))
				wave += 0.046 * chirp * sin(TAU * pitch * t + 18 * sin(t * 32))
			"snow", "ridge":
				var pitch := 530 if kind == "snow" else 235
				wave += gust * (mid * 0.14 + 0.048 * sin(TAU * pitch * t + 30 * sin(t * 1.8)))
			"sand": wave += (noise - mid) * gust * 0.12
			"lava": wave += 0.08 * sin(TAU * 48 * t + 2 * gust) + (noise if noise > 0.998 else 0.0) * 0.44
			"allied": wave += 0.05 * sin(TAU * 120 * t) + 0.024 * gust * sin(TAU * 360 * t)
			"china": wave += 0.05 * sin(TAU * 100 * t) + 0.034 * sin(TAU * 210 * t + 6 * gust) + mid * 0.08
			"soviet": wave += 0.08 * sin(TAU * 58 * t) + (mid + 0.1) * 0.18 * pow(maxf(0, sin(TAU * t * 2)), 8)
			"city": wave += 0.05 * sin(TAU * 100 * t) + gust * 0.035 * sin(TAU * 151 * t)
		raw[i] = wave
	# Equal-power crossfade from tail into head for a seamless loop without volume dips.
	var pcm := PackedByteArray()
	pcm.resize(SAMPLES * 2)
	for i in SAMPLES:
		var s := raw[i]
		if i < FADE_SAMPLES:
			var a := float(i) / float(FADE_SAMPLES)
			s = s * sqrt(a) + raw[SAMPLES + i] * sqrt(1.0 - a)
		pcm.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 32767))
	var clip := AudioStreamWAV.new()
	clip.format = AudioStreamWAV.FORMAT_16_BITS
	clip.mix_rate = RATE
	clip.data = pcm
	clip.loop_mode = AudioStreamWAV.LOOP_FORWARD
	clip.loop_end = SAMPLES
	return clip
