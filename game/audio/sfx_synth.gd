extends RefCounted
## Synthesized sound effects (lane sfx-synth): the UI sounds plus pickup / deposit / hero knockout / respawn, made
## here from PCM in the same way as game/audio/chimes.gd (no audio files; made by us, so the picks page plays exactly
## what the game plays). Each id has VARIANTS takes that differ in character so Owen can pick one by ear:
##   s1 (variant 0) = wood: marimba bars and woodblock ticks
##   s2 (variant 1) = pluck: Karplus-Strong plucked strings (muted to bright)
##   s3 (variant 2) = soft: felt thumps, sine bloops and airy noise sweeps
## A sound = a list of layers mixed into one buffer, each with a linear attack and an exponential decay
## (multiplicative recurrence):
##   tone  = one-cycle wavetable oscillator (sine / soft / triangle), optional exponential pitch glide and 2-op FM
##   noise = own LCG noise through a 2x-oversampled state-variable filter (low / band / high pass), optional sweep
##   pluck = Karplus-Strong string with an allpass for exact tuning
## No sin()/exp() per sample, and never the game's RNG (the sim is lockstep-deterministic): the noise comes from a
## private LCG seeded per layer, so every build is bit-identical. Then a 1 ms fade-in and a 6-40 ms fade-out (no
## clicks), normalised to PEAK. Mono, 22050 Hz, 16-bit, no loop. Building all 48 takes a fraction of a second.

const RATE := 22050
const TABLE := 2048                   # one cycle of each waveform
const MASK := TABLE - 1
const PEAK := 0.25                    # -12 dBFS: a touch under the chimes (-10)
const VARIANTS := 3
const IDS := ["ui_click", "ui_open", "ui_close", "ui_toggle", "ui_tab", "ui_deny", "ui_place", "ui_cancel", "ui_road",
		"ui_pause", "ui_speed", "ui_waypoint", "pickup", "deposit", "hero_knockout", "hero_respawn"]

## id -> one short title per variant (also used by tools/sfx_render.gd for the picks page)
const TITLES := {
	"ui_click": ["soft wooden tick", "muted pluck", "short felt thump"],
	"ui_open": ["two wooden notes up (C5-G5)", "two plucks up (E5-A5)", "soft airy swoosh up"],
	"ui_close": ["two wooden notes down (G5-C5)", "two plucks down (A5-E5)", "soft airy swoosh down"],
	"ui_toggle": ["wooden click-clack", "bright short pluck", "soft rising bloop"],
	"ui_tab": ["hollow wooden knock", "short plucked note", "felt tap"],
	"ui_deny": ["two low wooden knocks", "two low muted plucks, falling", "soft reedy falling hum"],
	"ui_place": ["woodblock thunk", "low pluck with a thump", "deep felt thump"],
	"ui_cancel": ["two falling wooden ticks", "two damped plucks, falling", "soft falling puff"],
	"ui_road": ["stone tap", "gravel crunch", "soft dirt pat"],
	"ui_pause": ["wooden fifth (C5+G5)", "plucked fifth (G4+D5)", "soft low tock"],
	"ui_speed": ["quick rising ticks", "pluck flick up (G5-C6)", "soft zip up"],
	"ui_waypoint": ["ringing marimba note (A5)", "high pluck with shimmer", "water drop"],
	"pickup": ["wooden tok-tik up", "pluck pop with a rustle", "two bubble pops"],
	"deposit": ["crate thunk and settle", "three drops falling (A5-E5-C5)", "soft thud and rustle"],
	"hero_knockout": ["wooden notes falling (G4-E4-C4)", "low plucks falling (E4-C4-A3)", "falling tone and a soft thud"],
	"hero_respawn": ["wooden notes rising (G4-C5-D5-G5)", "harp run up (C4-G4-C5-E5-G5)", "soft swell rising an octave"],
}

const A3 := 220.0
const AB3 := 207.65
const C4 := 261.63
const E4 := 329.63
const G4 := 392.0
const C5 := 523.25
const D5 := 587.33
const E5 := 659.25
const G5 := 783.99
const A5 := 880.0
const B5 := 987.77
const C6 := 1046.5
const E6 := 1318.51

static var _cache := {}               # "id#variant" -> AudioStreamWAV (guarded by _lock: warmed on a worker thread)
static var _waves: Array = []         # [sine, soft, triangle] PackedFloat32Array, built once under _lock
static var _lock := Mutex.new()

static func has(id: String) -> bool:
	return TITLES.has(id)

static func title(id: String, variant: int) -> String:
	if not has(id):
		return ""
	return TITLES[id][clampi(variant, 0, VARIANTS - 1)]

## The cached sound for (id, variant), built on first use. Unknown id -> null; variant is clamped to 0..VARIANTS-1.
static func stream(id: String, variant: int = 0) -> AudioStreamWAV:
	if not has(id):
		return null
	variant = clampi(variant, 0, VARIANTS - 1)
	var key := "%s#%d" % [id, variant]
	_lock.lock()
	var w: AudioStreamWAV = _cache.get(key)
	_lock.unlock()
	if w == null:
		w = build(id, variant)
		_lock.lock()
		if _cache.has(key):
			w = _cache[key]                   # another thread finished first: one stream per (id, variant)
		else:
			_cache[key] = w
		_lock.unlock()
	return w

static func is_cached(id: String, variant: int = 0) -> bool:
	_lock.lock()
	var c := _cache.has("%s#%d" % [id, clampi(variant, 0, VARIANTS - 1)])
	_lock.unlock()
	return c

## Builds every variant of the given ids into the cache (meant for a WorkerThreadPool task at startup).
static func warm(ids: Array = IDS) -> void:
	for id in ids:
		for v in VARIANTS:
			stream(id, v)

# --- Sound designs --------------------------------------------------------------------------------------------------

## [length s, layers]; a layer entry may be an Array of layers (from _mar/_tick), flattened by build().
static func _spec(id: String, v: int) -> Array:
	match id:
		"ui_click":
			match v:
				0: return [0.06, [_tick(0.0, 1300.0, 1.0)]]                                        # soft wooden tick
				1: return [0.08, [_pluck(0.0, E5, 1.0, 0.025, 0.35)]]                              # muted pluck
				_: return [0.07, [_glide(_sine(0.0, 210.0, 1.0, 0.02, 0.002), 150.0, 0.03),        # short felt thump
						_noise(0.0, 0, 900.0, 0.35, 0.008)]]
		"ui_open":
			match v:
				0: return [0.22, [_mar(0.0, C5, 0.8, 0.07), _mar(0.06, G5, 1.0, 0.08)]]            # two wooden notes up
				1: return [0.22, [_pluck(0.0, E5, 0.8, 0.08, 0.5), _pluck(0.055, A5, 1.0, 0.09, 0.5)]]  # two plucks up
				_: return [0.2, [_sweep(_noise(0.0, 1, 700.0, 1.0, 0.06, 0.07, 0.5), 2600.0, 0.15),  # airy swoosh up
						_glide(_sine(0.03, C5, 0.35, 0.06, 0.04), G5, 0.1)]]
		"ui_close":
			match v:
				0: return [0.22, [_mar(0.0, G5, 0.8, 0.07), _mar(0.06, C5, 1.0, 0.08)]]            # two wooden notes down
				1: return [0.22, [_pluck(0.0, A5, 0.8, 0.08, 0.5), _pluck(0.055, E5, 1.0, 0.09, 0.5)]]  # two plucks down
				_: return [0.2, [_sweep(_noise(0.0, 1, 2600.0, 1.0, 0.06, 0.05, 0.5), 700.0, 0.15),  # airy swoosh down
						_glide(_sine(0.02, G5, 0.35, 0.06, 0.04), C5, 0.1)]]
		"ui_toggle":
			match v:
				0: return [0.08, [_tick(0.0, 1700.0, 0.8), _tick(0.035, 1250.0, 1.0)]]             # wooden click-clack
				1: return [0.09, [_pluck(0.0, C6, 1.0, 0.04, 0.6)]]                                # bright short pluck
				_: return [0.08, [_glide(_sine(0.0, 480.0, 1.0, 0.025, 0.002), 820.0, 0.03)]]     # soft rising bloop
		"ui_tab":
			match v:
				0: return [0.06, [_tick(0.0, 900.0, 1.0), _sine(0.0, 450.0, 0.5, 0.015)]]          # hollow wooden knock
				1: return [0.07, [_pluck(0.0, D5, 1.0, 0.03, 0.45)]]                               # short plucked note
				_: return [0.06, [_sine(0.0, 330.0, 1.0, 0.014), _noise(0.0, 0, 1400.0, 0.3, 0.006)]]  # felt tap
		"ui_deny":
			match v:
				0: return [0.26, [_tick(0.0, 520.0, 1.0), _sine(0.0, 260.0, 0.8, 0.03),           # two low wooden knocks
						_tick(0.12, 470.0, 0.9), _sine(0.12, 233.0, 0.7, 0.03)]]
				1: return [0.27, [_pluck(0.0, A3, 1.0, 0.07, 0.4), _pluck(0.11, AB3, 0.9, 0.08, 0.4)]]  # two muted plucks, falling
				_: return [0.26, [_fm(_glide(_tone(0.0, 300.0, 1.0, 0.12, 0.01, 2), 210.0, 0.2), 1.0, 0.8, 0.1)]]  # reedy falling hum
		"ui_place":
			match v:
				0: return [0.12, [_tick(0.0, 700.0, 1.0), _glide(_sine(0.0, 350.0, 0.9, 0.035), 320.0, 0.03),  # woodblock thunk
						_noise(0.0, 0, 1500.0, 0.3, 0.012)]]
				1: return [0.14, [_pluck(0.0, G4, 1.0, 0.06, 0.45), _sine(0.0, 130.0, 0.6, 0.03)]]  # low pluck + thump
				_: return [0.12, [_glide(_sine(0.0, 170.0, 1.0, 0.04, 0.002), 105.0, 0.05),       # deep felt thump
						_noise(0.0, 0, 500.0, 0.5, 0.02)]]
		"ui_cancel":
			match v:
				0: return [0.11, [_tick(0.0, 1100.0, 0.9), _tick(0.045, 750.0, 1.0)]]             # two falling ticks
				1: return [0.13, [_pluck(0.0, C5, 0.8, 0.03, 0.4), _pluck(0.045, G4, 1.0, 0.04, 0.4)]]  # damped plucks, falling
				_: return [0.12, [_sweep(_noise(0.0, 0, 2200.0, 1.0, 0.035, 0.003), 400.0, 0.08),  # soft falling puff
						_glide(_sine(0.0, 420.0, 0.4, 0.03), 300.0, 0.06)]]
		"ui_road":
			match v:
				0: return [0.08, [_noise(0.0, 1, 1900.0, 1.0, 0.012, 0.0005, 0.25),               # stone tap
						_sine(0.0, 950.0, 0.5, 0.008), _sine(0.0, 2300.0, 0.25, 0.004)]]
				1: return [0.09, [_noise(0.0, 1, 2600.0, 0.8, 0.008, 0.0005, 0.5),                # gravel crunch
						_noise(0.016, 1, 1800.0, 1.0, 0.01, 0.0005, 0.5), _noise(0.037, 1, 2200.0, 0.7, 0.012, 0.0005, 0.5),
						_noise(0.0, 0, 500.0, 0.4, 0.03)]]
				_: return [0.09, [_noise(0.0, 0, 900.0, 1.0, 0.025, 0.002), _sine(0.0, 140.0, 0.6, 0.02)]]  # soft dirt pat
		"ui_pause":
			match v:
				0: return [0.15, [_mar(0.0, C5, 0.8, 0.06), _mar(0.0, G5, 0.6, 0.05)]]             # wooden fifth
				1: return [0.15, [_pluck(0.0, G4, 0.9, 0.07, 0.5), _pluck(0.008, D5, 0.7, 0.06, 0.5)]]  # plucked fifth
				_: return [0.14, [_glide(_tone(0.0, G4, 1.0, 0.04, 0.002, 1), 370.0, 0.05)]]      # soft low tock
		"ui_speed":
			match v:
				0: return [0.08, [_tick(0.0, 1200.0, 0.8), _tick(0.03, 1550.0, 1.0)]]             # quick rising ticks
				1: return [0.12, [_pluck(0.0, G5, 0.8, 0.04, 0.55), _pluck(0.03, C6, 1.0, 0.05, 0.55)]]  # pluck flick up
				_: return [0.09, [_glide(_sine(0.0, 600.0, 1.0, 0.03, 0.002), 1250.0, 0.05)]]     # soft zip up
		"ui_waypoint":
			match v:
				0: return [0.15, [_mar(0.0, A5, 1.0, 0.07)]]                                       # ringing marimba note
				1: return [0.15, [_pluck(0.0, C6, 1.0, 0.06, 0.6), _pluck(0.02, E6, 0.5, 0.05, 0.6)]]  # pluck + shimmer
				_: return [0.1, [_glide(_sine(0.0, 700.0, 1.0, 0.03), 1500.0, 0.025)]]            # water drop
		"pickup":
			match v:
				0: return [0.19, [_mar(0.0, E5, 0.8, 0.05), _mar(0.045, B5, 1.0, 0.07)]]           # wooden tok-tik up
				1: return [0.18, [_noise(0.0, 1, 3000.0, 0.35, 0.03, 0.004, 0.6),                 # pluck pop + rustle
						_pluck(0.015, A5, 1.0, 0.08, 0.55)]]
				_: return [0.16, [_glide(_sine(0.0, 400.0, 1.0, 0.035, 0.002), 900.0, 0.04),      # two bubble pops
						_glide(_sine(0.06, 900.0, 0.6, 0.03, 0.002), 1400.0, 0.03)]]
		"deposit":
			match v:
				0: return [0.22, [_tick(0.0, 520.0, 1.0), _glide(_sine(0.0, 260.0, 1.0, 0.05), 230.0, 0.04),  # crate thunk
						_noise(0.0, 0, 1200.0, 0.4, 0.02), _tick(0.075, 760.0, 0.45)]]
				1: return [0.23, [_pluck(0.0, A5, 0.8, 0.05, 0.55), _pluck(0.04, E5, 0.85, 0.05, 0.55),  # three drops
						_pluck(0.08, C5, 1.0, 0.07, 0.55)]]
				_: return [0.2, [_glide(_sine(0.0, 150.0, 1.0, 0.05, 0.003), 100.0, 0.05),        # soft thud + rustle
						_noise(0.005, 1, 1300.0, 0.5, 0.05, 0.012, 0.7)]]
		"hero_knockout":
			match v:
				0: return [0.85, [_mar(0.0, G4, 0.8, 0.18), _mar(0.16, E4, 0.85, 0.2),             # wooden notes falling
						_mar(0.32, C4, 1.0, 0.3), _noise(0.32, 0, 300.0, 0.4, 0.06)]]
				1: return [0.85, [_pluck(0.0, E4, 0.8, 0.25, 0.45), _pluck(0.13, C4, 0.85, 0.28, 0.45),  # low plucks falling
						_pluck(0.26, A3, 1.0, 0.35, 0.4)]]
				_: return [0.85, [_glide(_tone(0.0, E4, 1.0, 0.3, 0.01, 1), 98.0, 0.5),            # falling tone + thud
						_glide(_sine(0.5, 110.0, 0.8, 0.08), 70.0, 0.08), _noise(0.5, 0, 350.0, 0.6, 0.05)]]
		"hero_respawn":
			match v:
				0: return [0.8, [_mar(0.0, G4, 0.7, 0.15), _mar(0.09, C5, 0.75, 0.15),             # wooden notes rising
						_mar(0.18, D5, 0.85, 0.18), _mar(0.27, G5, 1.0, 0.3)]]
				1: return [0.85, [_pluck(0.0, C4, 0.7, 0.3, 0.5), _pluck(0.06, G4, 0.75, 0.3, 0.5),  # harp run up
						_pluck(0.12, C5, 0.8, 0.3, 0.5), _pluck(0.18, E5, 0.9, 0.3, 0.5), _pluck(0.24, G5, 1.0, 0.35, 0.5)]]
				_: return [0.85, [_glide(_tone(0.0, C4, 1.0, 0.35, 0.3, 1), C5, 0.45),             # soft swell rising
						_glide(_sine(0.0, G4, 0.4, 0.35, 0.3), G5, 0.45),
						_sweep(_noise(0.0, 1, 500.0, 0.3, 0.2, 0.25, 0.6), 2500.0, 0.4)]]
	return []

# Layer helpers. at / atk / tau / glide / sweep in seconds; gain is relative (the mix is normalised).
static func _tone(at: float, hz: float, gain: float, tau: float, atk: float = 0.001, wave: int = 0) -> Dictionary:
	return {"k": 0, "at": at, "hz": hz, "gain": gain, "tau": tau, "atk": atk, "wave": wave}

static func _sine(at: float, hz: float, gain: float, tau: float, atk: float = 0.001) -> Dictionary:
	return _tone(at, hz, gain, tau, atk, 0)

static func _glide(l: Dictionary, to_hz: float, time: float) -> Dictionary:
	return l.merged({"to": to_hz, "glide": time}, true)

static func _fm(l: Dictionary, ratio: float, index: float, tau: float) -> Dictionary:
	return l.merged({"fm": ratio, "fmi": index, "fmtau": tau}, true)

## mode 0 low pass, 1 band pass, 2 high pass; q = damping (1/Q), lower = narrower
static func _noise(at: float, mode: int, fc: float, gain: float, tau: float, atk: float = 0.001, q: float = 1.4) -> Dictionary:
	return {"k": 1, "at": at, "mode": mode, "fc": fc, "gain": gain, "tau": tau, "atk": atk, "q": q}

static func _sweep(l: Dictionary, to_fc: float, time: float) -> Dictionary:
	return l.merged({"fc_to": to_fc, "sweep": time}, true)

## bright = excitation low-pass (0..1, higher = brighter); tau = how fast the string is muted
static func _pluck(at: float, hz: float, gain: float, tau: float, bright: float) -> Dictionary:
	return {"k": 2, "at": at, "hz": hz, "gain": gain, "tau": tau, "atk": 0.0005, "bright": bright}

## a marimba bar: fundamental + the bar's 4x overtone, which dies fast
static func _mar(at: float, hz: float, gain: float, tau: float) -> Array:
	return [_sine(at, hz, gain, tau), _sine(at, hz * 4.0, gain * 0.3, tau * 0.25)]

## a woodblock tick: a short sine, an inharmonic overtone and a band-passed noise strike
static func _tick(at: float, hz: float, gain: float) -> Array:
	return [_sine(at, hz, gain, 0.012, 0.0005), _sine(at, hz * 2.76, gain * 0.45, 0.004, 0.0005),
			_noise(at, 1, minf(hz * 1.6, 4500.0), gain * 0.5, 0.003, 0.0005, 0.4)]

# --- Engine ---------------------------------------------------------------------------------------------------------

static func _get_waves() -> Array:
	_lock.lock()
	if _waves.is_empty():
		var sine := PackedFloat32Array()
		var soft := PackedFloat32Array()
		var tri := PackedFloat32Array()
		sine.resize(TABLE)
		soft.resize(TABLE)
		tri.resize(TABLE)
		for i in TABLE:
			var ph := TAU * float(i) / float(TABLE)
			sine[i] = sin(ph)
			soft[i] = (sin(ph) + 0.22 * sin(2.0 * ph) + 0.06 * sin(3.0 * ph)) / 1.2
			tri[i] = sin(ph) - sin(3.0 * ph) / 9.0 + sin(5.0 * ph) / 25.0 - sin(7.0 * ph) / 49.0
		_waves = [sine, soft, tri]
	var out := _waves
	_lock.unlock()
	return out

## Uncached build. Unknown id -> null; variant is clamped to 0..VARIANTS-1.
static func build(id: String, variant: int) -> AudioStreamWAV:
	if not has(id):
		return null
	variant = clampi(variant, 0, VARIANTS - 1)
	var spec := _spec(id, variant)
	var n := int(float(spec[0]) * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	buf.fill(0.0)
	var layers: Array = []
	for e in spec[1]:
		if e is Array:
			layers.append_array(e)
		else:
			layers.append(e)
	var waves := _get_waves()
	var li := 0
	for l: Dictionary in layers:
		var start := int(float(l["at"]) * RATE)
		if start < n:
			var rs := 0x2545F491 + 7919 * li + 104729 * variant
			match int(l["k"]):
				0: _add_tone(buf, start, l, waves)
				1: _add_noise(buf, start, l, rs)
				2: _add_pluck(buf, start, l, rs)
		li += 1
	return _to_wav(buf)

## the sample count a layer runs for: attack + 6 decay constants (-52 dB), clipped to the buffer
static func _end(n: int, start: int, atk_n: int, tau: float) -> int:
	return mini(n, start + atk_n + int(tau * 6.0 * RATE))

static func _atk_n(l: Dictionary) -> int:
	return maxi(int(float(l.get("atk", 0.001)) * RATE), 11)   # at least 0.5 ms: no click at a layer's start

static func _add_tone(buf: PackedFloat32Array, start: int, l: Dictionary, waves: Array) -> void:
	var tab: PackedFloat32Array = waves[int(l.get("wave", 0))]
	var sine: PackedFloat32Array = waves[0]
	var hz := float(l["hz"])
	var tau := float(l["tau"])
	var atk_n := _atk_n(l)
	var end := _end(buf.size(), start, atk_n, tau)
	var inc := hz * TABLE / RATE
	var glide_n := int(float(l.get("glide", 0.0)) * RATE)
	var r := 1.0
	if glide_n > 0:
		r = pow(float(l["to"]) / hz, 1.0 / glide_n)
	var a_step := float(l["gain"]) / atk_n
	var k := exp(-1.0 / (tau * RATE))
	var env := 0.0
	var ph := 0.0
	var fmi := float(l.get("fmi", 0.0)) * TABLE / TAU   # modulation index in table units
	if fmi == 0.0:
		for i in range(start, end):
			var j := i - start
			if j < atk_n:
				env = a_step * j
			else:
				env *= k
			buf[i] += tab[int(ph) & MASK] * env
			ph += inc
			if ph >= TABLE:
				ph -= TABLE
			if j < glide_n:
				inc *= r
		return
	var minc := inc * float(l.get("fm", 1.0))
	var kf := exp(-1.0 / (float(l.get("fmtau", tau)) * RATE))
	var mph := 0.0
	for i in range(start, end):
		var j := i - start
		if j < atk_n:
			env = a_step * j
		else:
			env *= k
		buf[i] += tab[int(ph + sine[int(mph) & MASK] * fmi) & MASK] * env
		ph += inc
		if ph >= TABLE:
			ph -= TABLE
		mph += minc
		if mph >= TABLE:
			mph -= TABLE
		fmi *= kf
		if j < glide_n:
			inc *= r
			minc *= r

static func _add_noise(buf: PackedFloat32Array, start: int, l: Dictionary, rs: int) -> void:
	var mode := int(l["mode"])
	var fc := minf(float(l["fc"]), 5500.0)
	var tau := float(l["tau"])
	var q := float(l.get("q", 1.4))
	var atk_n := _atk_n(l)
	var end := _end(buf.size(), start, atk_n, tau)
	var f := 2.0 * sin(PI * fc / (2.0 * RATE))           # 2x oversampled Chamberlin SVF
	var sweep_n := int(float(l.get("sweep", 0.0)) * RATE)
	var fr := 1.0
	if sweep_n > 0:
		fr = pow(minf(float(l["fc_to"]), 5500.0) / fc, 1.0 / sweep_n)
	var out_g := q if mode == 1 else 1.0                 # band pass: unity gain at the centre
	var a_step := float(l["gain"]) * out_g / atk_n
	var k := exp(-1.0 / (tau * RATE))
	var env := 0.0
	var s := rs & 0x7fffffff
	var low := 0.0
	var band := 0.0
	var high := 0.0
	for i in range(start, end):
		var j := i - start
		if j < atk_n:
			env = a_step * j
		else:
			env *= k
		s = (s * 1103515245 + 12345) & 0x7fffffff
		var x := float(s) * (2.0 / 2147483647.0) - 1.0
		low += f * band
		high = x - low - q * band
		band += f * high
		low += f * band
		high = x - low - q * band
		band += f * high
		var y := low
		if mode == 1:
			y = band
		elif mode == 2:
			y = high
		buf[i] += y * env
		if j < sweep_n:
			f *= fr

static func _add_pluck(buf: PackedFloat32Array, start: int, l: Dictionary, rs: int) -> void:
	var tau := float(l["tau"])
	var atk_n := _atk_n(l)
	var end := _end(buf.size(), start, atk_n, tau)
	# loop delay = N (line) + 0.5 (two-point average) + frac (first-order allpass) = RATE / hz
	var p := RATE / float(l["hz"])
	var nd := int(floor(p - 0.7))
	var frac := p - 0.5 - nd                              # 0.2 .. 1.2
	var c := (1.0 - frac) / (1.0 + frac)
	var d := PackedFloat32Array()
	d.resize(nd)
	var b := float(l.get("bright", 0.5))
	var s := rs & 0x7fffffff
	var y := 0.0
	var mean := 0.0
	for i in nd:
		s = (s * 1103515245 + 12345) & 0x7fffffff
		y += b * (float(s) * (2.0 / 2147483647.0) - 1.0 - y)
		d[i] = y
		mean += y
	mean /= nd
	var mx := 0.000001
	for i in nd:
		d[i] -= mean
		mx = maxf(mx, absf(d[i]))
	for i in nd:
		d[i] /= mx
	var a_step := float(l["gain"]) / atk_n
	var k := exp(-1.0 / (tau * RATE))
	var env := 0.0
	var idx := 0
	var last := 0.0
	var ax := 0.0
	var ay := 0.0
	for i in range(start, end):
		var j := i - start
		if j < atk_n:
			env = a_step * j
		else:
			env *= k
		var cur := d[idx]
		var avg := 0.5 * (cur + last) * 0.999
		last = cur
		ay = c * avg + ax - c * ay
		ax = avg
		d[idx] = ay
		idx += 1
		if idx == nd:
			idx = 0
		buf[i] += cur * env

## fades (1 ms in, 6-40 ms out, ending on an exact zero), normalises to PEAK and packs 16-bit PCM
static func _to_wav(buf: PackedFloat32Array) -> AudioStreamWAV:
	var n := buf.size()
	var fin := mini(22, n)
	var fade := clampi(int(n * 0.1), int(0.006 * RATE), int(0.04 * RATE))
	var peak := 0.000001
	for i in n:
		var v := buf[i]
		if i < fin:
			v *= float(i) / fin
		if i >= n - fade:
			v *= float(n - 1 - i) / fade
		buf[i] = v
		peak = maxf(peak, absf(v))
	var g := PEAK / peak * 32767.0
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in n:
		bytes.encode_s16(i * 2, int(buf[i] * g))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.loop_mode = AudioStreamWAV.LOOP_DISABLED
	w.data = bytes
	return w
